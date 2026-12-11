from scapy.all import Ether, IP, TCP, Raw, wrpcap
class Sess:
    def __init__(s, cip, sip, cport, sport, t0=1700000000.0):
        s.c, s.s, s.cp, s.sp, s.t, s.pk = cip, sip, cport, sport, t0, []
        s.cseq, s.sseq = 1000, 5000
        s._add(True, "S"); s.t += .01; s._add(False, "SA"); s.t += .01; s._add(True, "A")
    def _add(s, cli, flags, data=b""):
        a, b, sp, dp = (s.c, s.s, s.cp, s.sp) if cli else (s.s, s.c, s.sp, s.cp)
        seq, ack = (s.cseq, s.sseq) if cli else (s.sseq, s.cseq)
        p = Ether()/IP(src=a, dst=b)/TCP(sport=sp, dport=dp, flags=flags, seq=seq, ack=ack)/Raw(data)
        p.time = s.t; s.pk.append(p)
        n = len(data) + (1 if flags in ("S", "SA", "FA") else 0)
        if cli: s.cseq += n
        else: s.sseq += n
    def send(s, cli, data, dt=.05):
        s.t += dt; s._add(cli, "PA", data); s.t += .001; s._add(not cli, "A")
    def ack(s, dt): s.t += dt; s._add(True, "A")
    def close(s):
        s.t += .01; s._add(True, "FA"); s.t += .01; s._add(False, "FA"); s.t += .01; s._add(True, "A")
    def write(s, f): wrpcap(f, s.pk)

# IEC 104 helpers
# IEC 104 flow with 25 measure (TypeID 1) -> command (TypeID 45) transitions
import struct

def iframe(tx, type_id):
    asdu = struct.pack("<BBHH", type_id, 1, 3, 1) + b"\x01\x00\x00" + b"\x00"
    return struct.pack("<BBHH", 0x68, 4 + len(asdu), tx << 1, 0) + asdu

s = Sess("192.168.1.10", "10.20.30.40", 40001, 2404)
tx = 0
for i in range(25):
    for t in (1, 45):
        s.send(False, iframe(tx, t)); tx += 1
s.close()
s.write("flow_iec_invalid_command_transition.pcap")
