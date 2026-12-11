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

# Client 192.168.1.10 (configured as Restricted host) connects to a public, non whitelisted server
s = Sess("192.168.1.10", "93.184.216.34", 40006, 80)
s.send(True, b"GET / HTTP/1.1\r\nHost: example.com\r\nUser-Agent: curl/8.5.0\r\nAccept: */*\r\n\r\n")
body = b"<html><body>hello</body></html>"
s.send(False, b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: %d\r\n\r\n" % len(body) + body)
s.close()
s.write("flow_host_policy.pcap")
