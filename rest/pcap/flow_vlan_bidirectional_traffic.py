# Crafts flow_vlan_bidirectional_traffic.pcap: HTTP exchange on VLAN 15 between a local host and a remote server
from scapy.all import Ether, Dot1Q, IP, TCP, Raw, wrpcap

c, s = "192.168.1.10", "93.184.216.34"
cm, sm = "00:11:22:33:44:55", "66:77:88:99:aa:bb"
sp, dp, vlan = 50000, 80, 15
pkts, t = [], [1700000000.0]

def tcp(frm, flags, seq, ack, data=b""):
    src, dst, smac, dmac, ports = (c, s, cm, sm, (sp, dp)) if frm == "c" else (s, c, sm, cm, (dp, sp))
    p = Ether(src=smac, dst=dmac) / Dot1Q(vlan=vlan) / IP(src=src, dst=dst) / TCP(sport=ports[0], dport=ports[1], flags=flags, seq=seq, ack=ack)
    if data:
        p = p / Raw(data)
    t[0] += 0.01
    p.time = t[0]
    pkts.append(p)

req = b"GET / HTTP/1.1\r\nHost: example.com\r\nUser-Agent: curl/8.0\r\n\r\n"
rsp = b"HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 13\r\n\r\nHello, world!"
cs, ss = 1000, 5000
tcp("c", "S", cs, 0)
tcp("s", "SA", ss, cs + 1)
tcp("c", "A", cs + 1, ss + 1)
tcp("c", "PA", cs + 1, ss + 1, req)
tcp("s", "PA", ss + 1, cs + 1 + len(req), rsp)
tcp("c", "A", cs + 1 + len(req), ss + 1 + len(rsp))
tcp("c", "FA", cs + 1 + len(req), ss + 1 + len(rsp))
tcp("s", "FA", ss + 1 + len(rsp), cs + 2 + len(req))
tcp("c", "A", cs + 2 + len(req), ss + 2 + len(rsp))
wrpcap("flow_vlan_bidirectional_traffic.pcap", pkts)
