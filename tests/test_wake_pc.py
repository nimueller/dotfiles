# pyright: strict
import socket
import unittest
from unittest import mock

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
    hosts = [
        wake_pc.Host("phone", "AA:00:00:00:00:01", "10.0.0.6"),
        wake_pc.Host("Desk", "AA:00:00:00:00:02", "10.0.0.7"),
    ]

    def test_any_case(self) -> None:
        host = wake_pc.find_host(self.hosts, "desk")
        assert host is not None
        self.assertEqual(host.mac, "AA:00:00:00:00:02")

    def test_unknown(self) -> None:
        self.assertIsNone(wake_pc.find_host(self.hosts, "server"))


class ParseArguments(unittest.TestCase):
    def test_name(self) -> None:
        self.assertEqual(wake_pc.parse_arguments(["desk"]), wake_pc.Arguments("desk", False, True, []))

    def test_no_wait(self) -> None:
        self.assertEqual(wake_pc.parse_arguments(["--no-wait", "desk"]), wake_pc.Arguments("desk", False, False, []))

    def test_ssh_with_its_arguments(self) -> None:
        arguments = wake_pc.parse_arguments(["--ssh", "desk", "-l", "me", "uptime"])
        self.assertEqual(arguments, wake_pc.Arguments("desk", True, True, ["-l", "me", "uptime"]))

    def test_invalid(self) -> None:
        for args in [
            [],
            ["--ssh"],
            ["-h"],
            ["--ssh", "-l"],
            ["desk", "extra"],
            ["--no-wait", "desk", "extra"],
            ["--no-wait", "--ssh", "desk"],
            ["--ssh", "--no-wait", "desk"],
        ]:
            with self.subTest(args=args):
                self.assertIsNone(wake_pc.parse_arguments(args))


class SshCommand(unittest.TestCase):
    def test_connects_to_the_address_under_the_name(self) -> None:
        host = wake_pc.Host("desk", "AA:00:00:00:00:02", "10.0.0.7")
        self.assertEqual(
            wake_pc.ssh_command(host, ["uptime"]),
            ["ssh", "-o", "HostKeyAlias=desk", "10.0.0.7", "uptime"],
        )


class IsPortOpen(unittest.TestCase):
    def test_listening_and_closed(self) -> None:
        with socket.create_server(("127.0.0.1", 0)) as server:
            port = server.getsockname()[1]
            self.assertTrue(wake_pc.is_port_open("127.0.0.1", port))
        self.assertFalse(wake_pc.is_port_open("127.0.0.1", port))


class IsUp(unittest.TestCase):
    def check(self, *, port_open: bool, ping: bool, needs_ssh: bool) -> bool:
        with (
            mock.patch.object(wake_pc, "is_port_open", return_value=port_open),
            mock.patch.object(wake_pc, "answers_ping", return_value=ping),
        ):
            return wake_pc.is_up("10.0.0.7", needs_ssh)

    def test_ping_is_enough_without_ssh(self) -> None:
        self.assertTrue(self.check(port_open=False, ping=True, needs_ssh=False))

    def test_ssh_needs_the_port(self) -> None:
        self.assertFalse(self.check(port_open=False, ping=True, needs_ssh=True))
        self.assertTrue(self.check(port_open=True, ping=False, needs_ssh=True))

    def test_nothing_answers(self) -> None:
        self.assertFalse(self.check(port_open=False, ping=False, needs_ssh=False))


if __name__ == "__main__":
    unittest.main()
