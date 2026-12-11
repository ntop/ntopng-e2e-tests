# ICMP echo requests to the subnet broadcast (non-UDP, broadcast dst IP and MAC)
from scapy.all import *
conf.verb = 0
p = []
for i in range(3):
    x = Ether(src="02:00:00:00:00:01", dst="ff:ff:ff:ff:ff:ff")/IP(src="192.168.1.10", dst="192.168.1.255")/ICMP(id=1, seq=i)/Raw(b"abcdefgh")
    x.time = 1700000000.0 + i
    p.append(x)
wrpcap("pcap/flow_broadcast_non_udp_traffic.pcap", p)
