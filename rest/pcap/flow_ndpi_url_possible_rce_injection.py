# Crafts one HTTP flow whose URL starts with /shell? (nDPI "RCE Injection" risk)
from scapy.all import Ether, IP, TCP, wrpcap
c, s, cp, sp = "127.0.0.1", "127.0.0.1", 51184, 80
c, s = "192.168.1.10", "203.0.113.20"
eth_c, eth_s = "00:11:22:33:44:55", "66:77:88:99:aa:bb"
pk, t, seq_c, seq_s = [], 1700000000.0, 1000, 5000
def add(src, dst, flags, payload=b""):
    global t, seq_c, seq_s
    cl = src == c
    sq, ak = (seq_c, seq_s) if cl else (seq_s, seq_c)
    p = Ether(src=eth_c if cl else eth_s, dst=eth_s if cl else eth_c) / IP(src=src, dst=dst) / TCP(sport=cp if cl else sp, dport=sp if cl else cp, flags=flags, seq=sq, ack=ak if "A" in flags else 0) / payload
    p.time = t; t += 0.01; pk.append(p)
    adv = len(payload) + (1 if ("S" in flags or "F" in flags) else 0)
    if cl: seq_c += adv
    else: seq_s += adv
add(c, s, "S"); add(s, c, "SA"); add(c, s, "A")
add(c, s, "PA", b"GET /shell?cmd=id HTTP/1.1\r\nHost: www.example.com\r\nUser-Agent: curl/8.0\r\nAccept: */*\r\n\r\n")
add(s, c, "A")
add(s, c, "PA", b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
add(c, s, "A"); add(c, s, "FA"); add(s, c, "FA"); add(c, s, "A")
wrpcap("pcap/flow_ndpi_url_possible_rce_injection.pcap", pk)
