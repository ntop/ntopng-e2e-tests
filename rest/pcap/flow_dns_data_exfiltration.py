# Rewrites the nDPI dns_exfiltration.pcap so every packet carries the same DNS transaction id.
# ntopng splits UDP/53 flows per transaction id (NetworkInterface.cpp private_flow_id), so a
# single flow needs > 10 packets with the same id for dns_data_exfiltration to fire.
import sys
from scapy.all import rdpcap, wrpcap, UDP, IP, DNS
pkts = rdpcap(sys.argv[1])[:40]
for p in pkts:
    p[DNS].id = 0x1234
    del p[IP].chksum, p[UDP].chksum, p[IP].len, p[UDP].len
wrpcap(sys.argv[2], pkts)
