# Crafts flow_zero_tcp_window.pcap: a TCP transfer where the receiver announces window 0 (buffer full)
from scapy.all import Ether, IP, TCP, Raw, wrpcap

c, s = "192.168.1.10", "10.20.30.40"
cm, sm = "00:11:22:33:44:55", "66:77:88:99:aa:bb"
sp, dp = 50000, 5001
pkts, t = [], [1700000000.0]

def add(src, p):
    t[0] += 0.01
    p.time = t[0]
    pkts.append(p)

def tcp(frm, flags, seq, ack, win, data=b""):
    ip, mac, o = (c, cm, sm) if frm == "c" else (s, sm, cm)
    dst = s if frm == "c" else c
    ports = (sp, dp) if frm == "c" else (dp, sp)
    p = Ether(src=mac, dst=o) / IP(src=ip, dst=dst) / TCP(sport=ports[0], dport=ports[1], flags=flags, seq=seq, ack=ack, window=win)
    if data:
        p = p / Raw(data)
    add(frm, p)

cs, ss = 1000, 5000
tcp("c", "S", cs, 0, 64240)
tcp("s", "SA", ss, cs + 1, 64240)
tcp("c", "A", cs + 1, ss + 1, 64240)
seq = cs + 1
for i in range(3):
    tcp("c", "PA", seq, ss + 1, 64240, b"x" * 1000)
    seq += 1000
    tcp("s", "A", ss + 1, seq, 64240 if i < 2 else 0)  # receiver buffer full on the last ACK
tcp("c", "PA", seq, ss + 1, 64240, b"x" * 1)  # window probe
seq += 1
tcp("s", "A", ss + 1, seq, 0)
tcp("c", "FA", seq, ss + 1, 64240)
tcp("s", "FA", ss + 1, seq + 1, 64240)
tcp("c", "A", seq + 1, ss + 2, 64240)
wrpcap("flow_zero_tcp_window.pcap", pkts)
