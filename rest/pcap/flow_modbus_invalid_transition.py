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

# Modbus/TCP flow lasting 2 h: function code pairs 3->3, 3->6, 6->6, 6->3 are
# learned in the first seconds, the new pair 3->16 appears after the 1 h learning period.
import struct

def req(tid, fc, body): return struct.pack(">HHHBB", tid, 0, 2 + len(body), 1, fc) + body

s = Sess("192.168.1.10", "10.20.30.40", 40003, 502)
tid = 0
for fc in (3, 6, 3, 6):
    tid += 1
    if fc == 3:
        s.send(True, req(tid, 3, struct.pack(">HH", 0, 2))); s.send(False, req(tid, 3, b"\x04\x00\x01\x00\x02"))
    else:
        s.send(True, req(tid, 6, struct.pack(">HH", 1, 5))); s.send(False, req(tid, 6, struct.pack(">HH", 1, 5)))
for i in range(240):  # one keepalive ACK every 30 s for 2 h
    s.ack(30)
s.send(True, req(9, 3, struct.pack(">HH", 0, 2))); s.send(False, req(9, 3, b"\x04\x00\x01\x00\x02"))
s.send(True, req(10, 16, struct.pack(">HHBH", 2, 1, 2, 7)))
s.send(False, req(10, 16, struct.pack(">HH", 2, 1)))
s.close()
s.write("flow_modbus_invalid_transition.pcap")
