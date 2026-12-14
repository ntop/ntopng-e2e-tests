# Large pings as sent by Linux ping -s 1000: the timestamp at the beginning of the payload changes,
# the rest of the payload is the same in every packet, so no exfiltration must be reported
import struct
from scapy.all import *
conf.verb = 0
cli, srv = "192.168.1.10", "203.0.113.20"
cmac, smac = "02:00:00:00:00:01", "02:00:00:00:00:02"
pattern = bytes((i + 16) % 256 for i in range(1000 - 16))
p = []
for seq in range(10):
    ts = 1700000000.0 + seq
    data = struct.pack("<QQ", int(ts), seq * 1000) + pattern
    req = Ether(src=cmac, dst=smac)/IP(src=cli, dst=srv)/ICMP(type=8, id=4321, seq=seq)/Raw(data)
    rep = Ether(src=smac, dst=cmac)/IP(src=srv, dst=cli)/ICMP(type=0, id=4321, seq=seq)/Raw(data)
    req.time, rep.time = ts, ts + 0.01
    p += [req, rep]
wrpcap("pcap/flow_data_exfiltration_ping.pcap", p)
