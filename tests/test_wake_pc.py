# pyright: strict
import unittest

from helpers import load

wake_pc = load("pkgs/scripts/wake-pc.py")

# As the box answers; made-up names and addresses
ENTRY = b"""<?xml version="1.0"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>
<u:GetGenericHostEntryResponse xmlns:u="urn:dslforum-org:service:Hosts:1">
<NewIPAddress>10.0.0.7</NewIPAddress>
<NewMACAddress>12:34:56:78:9A:BC</NewMACAddress>
<NewHostName>desk</NewHostName>
</u:GetGenericHostEntryResponse></s:Body></s:Envelope>"""

FAULT = b"""<?xml version="1.0"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body><s:Fault>
<faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring>
<detail><UPnPError xmlns="urn:dslforum-org:control-1-0">
<errorCode>714</errorCode><errorDescription>NoSuchEntryInArray</errorDescription>
</UPnPError></detail></s:Fault></s:Body></s:Envelope>"""


class Soap(unittest.TestCase):
    def test_request_carries_the_arguments(self) -> None:
        request = wake_pc.soap_request("X_AVM-DE_WakeOnLANByMACAddress", {"NewMACAddress": "12:34:56:78:9A:BC"})
        self.assertIn(b"<NewMACAddress>12:34:56:78:9A:BC</NewMACAddress>", request)
        self.assertIn(b'<u:X_AVM-DE_WakeOnLANByMACAddress xmlns:u="urn:dslforum-org:service:Hosts:1">', request)

    def test_response_fields(self) -> None:
        fields = wake_pc.response_fields(ENTRY)
        self.assertEqual((fields["NewHostName"], fields["NewMACAddress"]), ("desk", "12:34:56:78:9A:BC"))

    def test_upnp_error(self) -> None:
        self.assertEqual(wake_pc.upnp_error(FAULT), "714 NoSuchEntryInArray")

    def test_no_xml(self) -> None:
        self.assertEqual(wake_pc.upnp_error(b"not xml"), "")


class FindHost(unittest.TestCase):
    hosts = [wake_pc.Host("phone", "AA:00:00:00:00:01"), wake_pc.Host("Desk", "AA:00:00:00:00:02")]

    def test_any_case(self) -> None:
        host = wake_pc.find_host(self.hosts, "desk")
        assert host is not None
        self.assertEqual(host.mac, "AA:00:00:00:00:02")

    def test_unknown(self) -> None:
        self.assertIsNone(wake_pc.find_host(self.hosts, "server"))


if __name__ == "__main__":
    unittest.main()
