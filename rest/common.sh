#!/bin/bash
#
# Shared configuration and helpers for the ntopng REST e2e tests.
#
# Sourced by:
#   run.sh      - argument parsing, orchestration, result aggregation
#   run-one.sh  - execution of a single test on a given resource slot
#
# Nothing here is meant to be executed directly.
#

# These are normally exported by run.sh; keep sane defaults so that
# run-one.sh can also be launched by hand for debugging.
TESTS_PATH="${TESTS_PATH:-${PWD}}"
NTOPNG_ROOT="${NTOPNG_ROOT:-../../..}"
NTOPNG_BIN="${NTOPNG_BIN:-./ntopng}"

# Password of 'admin' in the tests with 'login: true' (exported: the test
# scripts are run by ntopng and read it from the environment)
export NTOPNG_TEST_ADMIN_PASSWORD="E2e_Admin_pw_1"

# ThreadSanitizer (ntopng built with --with-thread-sanitizer): the races of the
# libraries that are not instrumented are suppressed in tsan.supp
export TSAN_OPTIONS="${TSAN_OPTIONS:-suppressions=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tsan.supp second_deadlock_stack=1}"

RUN_FROM_PACKAGES="${RUN_FROM_PACKAGES:-false}"
DEBUG_LEVEL="${DEBUG_LEVEL:-0}"
KEEP_RUNNING="${KEEP_RUNNING:-0}"

DEFAULT_PCAP="test_01.pcap"

# Tests with 'collector: nprobe': seconds nProbe has to read the pcap file (it
# keeps running when it cannot, e.g. a file name taken as an interface)
NPROBE_TIMEOUT=120

NOTIFICATIONS_ON="${NOTIFICATIONS_ON:-false}"
if [ -d ${HOME}/packager ]; then
    source ${HOME}/packager/utils/alerts.sh
    NOTIFICATIONS_ON=true
fi

#
# Compute the set of resources used by a test worker.
#
# Slot 0 keeps the historical single-instance layout, so that the default
# (sequential) run is behaviourally identical to the previous script.
# Slots >= 1 get an isolated HTTP port, Redis DB, data dir, pid file, ZMQ port
# and ClickHouse DB, so that several workers can run in parallel without clashing.
#
# Params:
# $1 - slot number (0 = sequential, >= 1 = parallel worker)
#
ntopng_slot_setup() {
    local slot="${1:-0}"

    # Exported: test scripts (run by ntopng) may read or seed Redis keys
    export NTOPNG_TEST_REDIS

    if [ "${slot}" -le 0 ]; then
        NTOPNG_TEST_DATADIR="${TESTS_PATH}/data"
        NTOPNG_TEST_REDIS="2"
        NTOPNG_TEST_HTTP_PORT="3333"
        NTOPNG_TEST_DB="ntopngtests"
        NTOPNG_TEST_INSTANCE="ntopng_test"
        NTOPNG_TEST_PID="./ntopng.pid"
        NTOPNG_TEST_ZMQ_PORT="5556"
        NTOPNG_TEST_PARALLEL=0
    else
        NTOPNG_TEST_DATADIR="${TESTS_PATH}/data/slot-${slot}"
        NTOPNG_TEST_REDIS="$((1 + slot))"
        NTOPNG_TEST_HTTP_PORT="$((3300 + slot))"
        NTOPNG_TEST_DB="ntopngtests_${slot}"
        NTOPNG_TEST_INSTANCE="ntopng_test_${slot}"
        NTOPNG_TEST_PID="./ntopng.slot-${slot}.pid"
        NTOPNG_TEST_ZMQ_PORT="$((5556 + slot))"
        NTOPNG_TEST_PARALLEL=1
    fi

    NTOPNG_TEST_CONF="${NTOPNG_TEST_DATADIR}/ntopng.conf"
    NTOPNG_TEST_CUSTOM_PROTOS="${NTOPNG_TEST_DATADIR}/protos.txt"
}

# Make defaults available to code that sources this file without a slot
ntopng_slot_setup 0

# Notifications: TESTS_LABEL (optional) prefixes the titles, e.g. [ASan] for the
# run on a build with the sanitizers

# Send a success alert
function send_success {
    TITLE="${TESTS_LABEL:+[${TESTS_LABEL}] }${1}"
    MESSAGE="${2}"

    if [ "${NOTIFICATIONS_ON}" = true ]; then
        sendSuccess "${TITLE}" "${MESSAGE}" ""
    else
        echo "[i] ${TITLE}: ${MESSAGE}"
    fi
}

# Send totals/summary to a secondary Discord channel (if configured)
function send_summary {
    TITLE="${TESTS_LABEL:+[${TESTS_LABEL}] }${1}"
    MESSAGE="${2}"

    if [ "${NOTIFICATIONS_ON}" = true ] && [ ! -z "${SUMMARY_DISCORD_WEBHOOK}" ]; then
        sendDiscordTo "${SUMMARY_DISCORD_WEBHOOK}" "${TITLE}" "${MESSAGE}"
    fi
}

# Send an error alert
function send_error {
    TITLE="${TESTS_LABEL:+[${TESTS_LABEL}] }${1}"
    MESSAGE="${2}"
    FILE_PATH="${3}"

    if [ "${NOTIFICATIONS_ON}" = true ]; then
        if [ ! -z "${FILE_PATH}" ]; then
            TITLE="${TITLE}: ${MESSAGE}"
        fi

        sendError "${TITLE}" "${MESSAGE}" "${FILE_PATH}"
    else
        echo "[!] ${TITLE}: ${MESSAGE}"

        if [ ! -z "${FILE_PATH}" ]; then
            cat "${FILE_PATH}"
        fi
    fi
}

check_connectivity() {
    URL="https://packages.ntop.org"
    CURL_FAIL_CODE=6
    CURL_LOG=$(mktemp)

    curl -ksSf "${URL}" > ${CURL_LOG} 2>&1

    if [ ! $? = ${CURL_FAIL_CODE} ]; then
        echo "[i] Connectivity ok"
    else
        send_error "Unable to run tests" "No connectivity, unable to run the tests" "${CURL_LOG}"
        exit 1
    fi

    if [ "${KEEP_RUNNING}" -eq "1" ]; then
        echo "[i] ntopng is reachable on port ${NTOPNG_TEST_HTTP_PORT}"
    fi
}

ntopng_cleanup() {
    # Make sure no other process is running
    if [ "${NTOPNG_TEST_PARALLEL}" -eq "1" ]; then
        # Only terminate this slot's ntopng, never a sibling worker's
        if [ -f "${NTOPNG_ROOT}/${NTOPNG_TEST_PID}" ]; then
            kill -9 "$(cat "${NTOPNG_ROOT}/${NTOPNG_TEST_PID}")" > /dev/null 2>&1 || true
            rm -f "${NTOPNG_ROOT}/${NTOPNG_TEST_PID}"
        fi
        pkill -9 -f "${NTOPNG_TEST_CONF}" > /dev/null 2>&1 || true
    else
        killall -9 ntopng > /dev/null 2>&1 || true
    fi

    # The nProbe of this slot only (tests with 'collector: nprobe')
    nprobe_cleanup

    # Cleanup old test stuff
    redis-cli -n "${NTOPNG_TEST_REDIS}" "flushdb" > /dev/null 2>&1
    rm -rf "${NTOPNG_TEST_DATADIR}"

    # Cleanup database if any
    if command -v clickhouse-client &> /dev/null; then
        clickhouse-client -q "DROP database IF EXISTS ${NTOPNG_TEST_DB}"
        clickhouse-client -q "DROP USER IF EXISTS ${NTOPNG_TEST_DB}_ro"
    fi
}

ntopng_init_conf() {
    # Prepare a custom protocols file to also check for custom protocols
    mkdir -p "${NTOPNG_TEST_DATADIR}"

    echo "-d=${NTOPNG_TEST_DATADIR}" > ${NTOPNG_TEST_CONF}
    echo "-r=@${NTOPNG_TEST_REDIS}" >> ${NTOPNG_TEST_CONF}
    echo "-p=${NTOPNG_TEST_CUSTOM_PROTOS}" >> ${NTOPNG_TEST_CONF}
    echo "-N=${NTOPNG_TEST_INSTANCE}" >> ${NTOPNG_TEST_CONF}
    echo "--http-port=${NTOPNG_TEST_HTTP_PORT}" >> ${NTOPNG_TEST_CONF}
    if [ "${NTOPNG_TEST_PARALLEL}" -eq "1" ]; then
        # Keep the default HTTPS port (3001) from clashing across workers
        echo "--https-port=0" >> ${NTOPNG_TEST_CONF}
    fi
    if [ "${KEEP_RUNNING}" -eq "0" ]; then
        echo "--shutdown-when-done" >> ${NTOPNG_TEST_CONF}
    fi
    if [ "${NTOPNG_TEST_LOGIN}" = "true" ]; then
        # Login enabled (test option 'login: true'): seed the admin account
        # with a non-default password, otherwise every page redirects to the
        # change-password form. ntopng keeps an existing admin password.
        local md5
        md5=$(echo -n "${NTOPNG_TEST_ADMIN_PASSWORD}" | md5sum | cut -d' ' -f1)
        redis-cli -n "${NTOPNG_TEST_REDIS}" mset \
            ntopng.user.admin.password "${md5}" \
            ntopng.user.admin.full_name "ntopng Administrator" \
            ntopng.user.admin.group administrator \
            ntopng.user.admin.allowed_nets "0.0.0.0/0,::/0" > /dev/null
    else
        echo "--disable-login=1" >> ${NTOPNG_TEST_CONF}
    fi
    echo "--dont-change-user" >> ${NTOPNG_TEST_CONF}
    echo "--pid=${NTOPNG_TEST_PID}" >> ${NTOPNG_TEST_CONF}
    echo "--dns-mode=2" >> ${NTOPNG_TEST_CONF}

    cat <<EOF >> "${NTOPNG_TEST_CUSTOM_PROTOS}"
# charles
host:"charles"@Charles

# sebastian
host:"sebastian"@Sebastian

# lando
host:"lando"@Lando

# sentinel
host:"sentinel.com"@Sentinel=1025
EOF
}

nprobe_cleanup() {
    pkill -9 -f "zmq://127\.0\.0\.1:${NTOPNG_TEST_ZMQ_PORT}( |$)" > /dev/null 2>&1 || true
}

#
# Feed ntopng with the flows of a pcap file read by nProbe (run in background
# by ntopng_run). nProbe is started when ntopng polls its ZMQ socket, after the
# pre script and the checks reload: the messages sent before are dropped, as
# ntopng has not subscribed to them yet. ntopng ends the collection when nProbe
# sends 'done' at the end of the pcap file, or with an error when no message
# arrives for a while (e.g. nProbe failed, or was stopped after NPROBE_TIMEOUT).
# Params:
# $1 - Pcap file
# $2 - ntopng output file
# $3 - nProbe extra options file
# $4 - nProbe output file
#
nprobe_run() {
    while ! grep -q "Collecting flows on" "${2}" 2> /dev/null; do
        sleep 1
    done

    timeout -k 10 "${NPROBE_TIMEOUT}" nprobe -i "${1}" -n none -T "@NTOPNG@" \
        --ntopng "zmq://127.0.0.1:${NTOPNG_TEST_ZMQ_PORT}" --zmq-probe-mode \
        --dont-drop-privileges $(cat "${3}") >> "${4}" 2>&1

    if [ "$?" -eq "124" ]; then
        echo "ERROR: nProbe still running after ${NPROBE_TIMEOUT} seconds: stopped" >> "${4}"
    fi
}

#
# Run ntopng
# Params:
# $1 - Pcap files (Optional)
# $2 - Pre Script (Optional)
# $3 - Runtime Script (Optional)
# $4 - Post Script (Optional)
# $5 - Script Output file
# $6 - ntopng Output file
# $7 - Local networks
# $8 - Extra options file
# $9 - Enable ClickHouse flow dump (true|false)
# $10 - Collector reading the pcap file (nprobe, empty when ntopng reads it)
# $11 - Collector extra options file
# $12 - Collector output file
#
ntopng_run() {
    local INPUT NPROBE_JOB

    if [ ! -z "${1}" ]; then
        # TODO handle folder with multiple PCAPs
        INPUT="${TESTS_PATH}/pcap/${PCAP}"
    else
        # Default PCAP
        INPUT="${TESTS_PATH}/pcap/${DEFAULT_PCAP}"
    fi

    if [ "${10}" = "nprobe" ]; then
        # nProbe reads the pcap file, ntopng collects its flows
        echo "-i=tcp://127.0.0.1:${NTOPNG_TEST_ZMQ_PORT}c" >> ${NTOPNG_TEST_CONF}
    else
        echo "-i=${INPUT}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ ! -z "${2}" ]; then
        if [ "${DEBUG_LEVEL}" -gt "0" ]; then
            echo "[D] Pre-script:"
            cat ${2}
        fi

        echo "--test-script-pre=bash ${2} >> ${5}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ ! -z "${3}" ]; then
        if [ "${DEBUG_LEVEL}" -gt "0" ]; then
            echo "[D] Runtime-script:"
            cat ${3}
        fi

        echo "--test-script=bash ${3} >> ${5}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ ! -z "${4}" ]; then
        if [ "${DEBUG_LEVEL}" -gt "0" ]; then
            echo "[D] Post-script:"
            cat ${4}
        fi

        echo "--test-script-post=bash ${4} >> ${5}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ ! -z "${7}" ]; then
        echo "-m=${7}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ ! -z "${8}" ]; then
        cat "${8}" >> ${NTOPNG_TEST_CONF}
    fi

    if [ "${9}" = "true" ]; then
        echo "-F=clickhouse;127.0.0.1;${NTOPNG_TEST_DB};default;;${NTOPNG_TEST_DB}_ro;${NTOPNG_TEST_DB}_ro" >> ${NTOPNG_TEST_CONF}
        # Enable flow dump for pcap (disabled by default)
        redis-cli -n "${NTOPNG_TEST_REDIS}" set "ntopng.prefs.dump_pcap_to_clickhouse" "1" > /dev/null
    fi

    # Start the test

    cd ${NTOPNG_ROOT};

    touch ${6}
    if [ "${10}" = "nprobe" ]; then
        nprobe_run "${INPUT}" "${6}" "${11}" "${12}" &
        NPROBE_JOB=$!
    fi

    if [ "${DEBUG_LEVEL}" -gt "0" ]; then

        echo "[D] Configuration:"
        cat ${NTOPNG_TEST_CONF}

        if [ "${10}" = "nprobe" ] && [ "${DEBUG_LEVEL}" -eq "1" ]; then
            # nprobe_run reads the ntopng output (with gdb, -D=2, start nProbe by hand)
            ${NTOPNG_BIN} ${NTOPNG_TEST_CONF} 2>&1 | tee ${6}
        else
            ${NTOPNG_BIN} ${NTOPNG_TEST_CONF}
        fi
    else
        ${NTOPNG_BIN} ${NTOPNG_TEST_CONF} > ${6} 2>&1
    fi

    if [ "${10}" = "nprobe" ]; then
        # Done already, unless ntopng failed before the end of the collection
        kill ${NPROBE_JOB} > /dev/null 2>&1
        wait ${NPROBE_JOB} 2> /dev/null
        nprobe_cleanup
    fi

    cd ${TESTS_PATH}
}

#
# Filter ntopng log
# Params:
# $1 - ntopng raw output file
# $2 - Filtered output file
#
filter_ntopng_log() {

    # Move to the ntopng folder to run addr2line
    cd ${NTOPNG_ROOT};

    # Filter log
    cat ${1} | grep -iE "ERROR:|WARNING:|Direct leak|^ +#[0-9]+ " > ${2}.stage1

    # Process filtered log
    touch ${2}
    while IFS= read -r line; do
        if [[ ${line} == *"    #"* ]] && [[ ${line} == *" 0x"* ]] && [[ ${line} != *" in "* ]]; then
            echo "${line}" | awk '{print $2}' | xargs addr2line -e ntopng >> ${2}
        else
            echo "${line}" >> ${2}
        fi
    done <${2}.stage1
    rm -f ${2}.stage1

    # Move log
    mv ${1} ${1}.stage1

    # Process raw log
    touch ${1}
    while IFS= read -r line; do
        if [[ ${line} == *"    #"* ]] && [[ ${line} == *" 0x"* ]] && [[ ${line} != *" in "* ]]; then
            echo "${line}" | awk '{print $2}' | xargs addr2line -e ntopng >> ${1}
        else
            echo "${line}" >> ${1}
        fi
    done <${1}.stage1
    rm -f ${1}.stage1

    cd ${TESTS_PATH}
}

#
# Sanitizer reports in an ntopng log, one FAIL line each with its count, for the
# reports of the tests that check the log while ntopng runs: LeakSanitizer
# reports at exit, after the checks (ntopng built with --with-leak-sanitizer)
# ThreadSanitizer reports are 'WARNING: ThreadSanitizer: <kind> (pid=N)'; the
# pid is dropped to count the same kind once
# Params:
# $1 - ntopng log
#
sanitizer_fails() {
    grep -E "ERROR: (AddressSanitizer|LeakSanitizer)|WARNING: ThreadSanitizer:|: runtime error:" "${1}" 2> /dev/null |
        sed -E 's/^==[0-9]*==//; s/ \(pid=[0-9]+\)//' |
        sort | uniq -c | sed -E "s#^ *([0-9]+) (.*)#FAIL  sanitizer (\1 times): \2, full report in ${1}#"
}

#
# Filter test output (JSON) to remove fields that can change
# Params:
# $1 - JSON file
# $2 - File with items to be ignores
#
filter_json() {
    TMP=${1}.1

    # Filter out fields in the 'ignore' section of the conf file
    if [ -s "${2}" ]; then
        cat ${1} | grep -v -f "${IGNORE}" > ${TMP}
        cat ${TMP} > ${1}
        /bin/rm -f ${TMP}
    fi

    # Filter out timestamps (1621612265) and duration (17:51:05)
    cat ${1} | grep -v "\"value\": [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]" | grep -v "\"label\": \"[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\"" > ${TMP}
    cat ${TMP} > ${1}
    /bin/rm -f ${TMP}
}

#
# Filter test output (CSV) to remove fields that can change
# Params:
# $1 - CSV file
# $2 - File with items to be ignores
#
filter_csv() {
    TMP=${1}.1

    # Filter out information unnecessary for comparison
    if [ -s "${2}" ]; then
        while read p; do
            cutting_value=$(head -n 1 ${1} | tr "|" " " | awk -v search="$p" '{ for(i=1; i<=NF; i++) if($i == search) print i }')
            cat ${TMP} | cut -d '|' --complement --fields=$cutting_value > ${TMP}
        done < "${IGNORE}"
    fi

    cat ${TMP} > ${1}

    /bin/rm -f ${TMP}
}
