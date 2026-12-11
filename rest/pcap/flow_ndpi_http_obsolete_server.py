# Crafts an HTTP flow whose response has "Server: Apache/2.2.15" (obsolete)
from scapy.all import *
c, s, cp, t = "192.168.1.10", "93.184.216.34", 40000, 1700000000.0
pk = []
def add(p):
    global t
    t += 0.01; p.time = t; pk.append(p)
ip = lambda a, b: IP(src=a, dst=b)
req = b"GET /index.html HTTP/1.1\r\nHost: example.com\r\nUser-Agent: Mozilla/5.0\r\nAccept: */*\r\n\r\n"
body = b"<html><body>hello</body></html>"
rsp = b"HTTP/1.1 200 OK\r\nServer: Apache/2.2.15 (CentOS)\r\nContent-Type: text/html\r\nContent-Length: %d\r\n\r\n" % len(body) + body
add(ip(c, s)/TCP(sport=cp, dport=80, flags="S", seq=100))
add(ip(s, c)/TCP(sport=80, dport=cp, flags="SA", seq=500, ack=101))
add(ip(c, s)/TCP(sport=cp, dport=80, flags="A", seq=101, ack=501))
add(ip(c, s)/TCP(sport=cp, dport=80, flags="PA", seq=101, ack=501)/req)
add(ip(s, c)/TCP(sport=80, dport=cp, flags="PA", seq=501, ack=101+len(req))/rsp)
add(ip(c, s)/TCP(sport=cp, dport=80, flags="A", seq=101+len(req), ack=501+len(rsp)))
add(ip(c, s)/TCP(sport=cp, dport=80, flags="FA", seq=101+len(req), ack=501+len(rsp)))
add(ip(s, c)/TCP(sport=80, dport=cp, flags="FA", seq=501+len(rsp), ack=102+len(req)))
add(ip(c, s)/TCP(sport=cp, dport=80, flags="A", seq=102+len(req), ack=502+len(rsp)))
wrpcap("flow_ndpi_http_obsolete_server.pcap", [Ether()/p for p in pk])
