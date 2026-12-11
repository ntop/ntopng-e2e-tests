# Crafts a UDP DNS response over 512 bytes with no EDNS0 option
from scapy.all import *
c, s, t = "192.168.1.10", "8.8.8.8", 1700000000.0
q = Ether()/IP(src=c, dst=s)/UDP(sport=53000, dport=53)/DNS(id=7, rd=1, qd=DNSQR(qname="big.example.com", qtype="TXT"))
rr = None
for i in range(4):
    r = DNSRR(rrname="big.example.com", type="TXT", ttl=60, rdata="y"*200)
    rr = r if rr is None else rr/r
a = Ether()/IP(src=s, dst=c)/UDP(sport=53, dport=53000)/DNS(id=7, qr=1, rd=1, ra=1, qd=DNSQR(qname="big.example.com", qtype="TXT"), an=rr, ancount=4)
q.time, a.time = t, t+0.02
print(len(bytes(a[UDP].payload)))
wrpcap("flow_ndpi_dns_large_packet.pcap", [q, a])
