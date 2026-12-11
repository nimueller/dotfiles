# pyright: strict
"""Wakes a computer of the home network through the FRITZ!Box:

  wake-pc NAME     wakes the device the box lists as NAME (Home Network >
                   Network; the case doesn't matter)

A magic packet sent from this machine only reaches the computer from inside
its network: through a VPN, the broadcast leaves by the local network instead,
and the box drops a packet sent to the computer's address once it has
forgotten the asleep computer's MAC address. The box itself can send the
packet inside the home network, over TR-064 (the "Hosts" service), as its web
UI does; it also knows the MAC address for the name.

The box is `fritz.box` (through a VPN, its DNS has to answer that name). It
may want a login for TR-064; that then lives in the keyring as "user:password":
  secret-tool store --label='FRITZ!Box' service fritzbox
Built with writePython3Bin (pkgs/default.nix), so the file has no shebang.
"""

import subprocess
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ElementTree
from dataclasses import dataclass

BOX_URL = "http://fritz.box:49000/upnp/control/hosts"
SERVICE = "urn:dslforum-org:service:Hosts:1"
WAKE_ACTION = "X_AVM-DE_WakeOnLANByMACAddress"
COUNT_ACTION = "GetHostNumberOfEntries"
ENTRY_ACTION = "GetGenericHostEntry"
SOAP_NAMESPACE = "http://schemas.xmlsoap.org/soap/envelope/"
SOAP_ENCODING = "http://schemas.xmlsoap.org/soap/encoding/"
TIMEOUT_SECONDS = 10
HTTP_UNAUTHORIZED = 401
KEYRING_ATTRIBUTES = ["service", "fritzbox"]
STORE_COMMAND = "secret-tool store --label='FRITZ!Box' service fritzbox"

Login = tuple[str, str]  # (user, password)


class Fail(Exception):
    """A reason to stop, for the user"""


@dataclass
class Host:
    name: str
    mac: str


def soap_request(action: str, arguments: dict[str, str]) -> bytes:
    envelope = ElementTree.Element(
        "s:Envelope",
        {"xmlns:s": SOAP_NAMESPACE, "s:encodingStyle": SOAP_ENCODING},
    )
    body = ElementTree.SubElement(envelope, "s:Body")
    call = ElementTree.SubElement(body, f"u:{action}", {"xmlns:u": SERVICE})
    for name, value in arguments.items():
        ElementTree.SubElement(call, name).text = value
    return ElementTree.tostring(envelope, encoding="utf-8", xml_declaration=True)


def response_fields(response: bytes) -> dict[str, str]:
    """The text of every element of a SOAP response by its local name:
    "NewHostName" of an answer, "errorCode" of a fault; empty for no XML"""
    try:
        root = ElementTree.fromstring(response)
    except ElementTree.ParseError:
        return {}
    fields: dict[str, str] = {}
    for element in root.iter():
        local_name = element.tag.rpartition("}")[2]
        fields[local_name] = (element.text or "").strip()
    return fields


def upnp_error(response: bytes) -> str:
    """ "714 NoSuchEntryInArray" from a SOAP fault, or "" without one"""
    fields = response_fields(response)
    parts = [fields.get("errorCode", ""), fields.get("errorDescription", "")]
    return " ".join(part for part in parts if part != "")


def find_host(hosts: list[Host], name: str) -> Host | None:
    for host in hosts:
        if host.name.casefold() == name.casefold():
            return host
    return None


def keyring_login() -> Login:
    lookup = subprocess.run(
        ["secret-tool", "lookup", *KEYRING_ATTRIBUTES],
        capture_output=True,
        text=True,
        check=False,
    )
    user, separator, password = lookup.stdout.strip().partition(":")
    if lookup.returncode != 0 or separator == "":
        raise Fail(f"The box wants a login. Store it as user:password: {STORE_COMMAND}")
    return user, password


class Box:
    """TR-064 calls to the box: without a login first, as boxes answer
    these ones without, and with the keyring's once the box asks for it"""

    def __init__(self) -> None:
        self.login: Login | None = None

    def call(self, action: str, arguments: dict[str, str]) -> dict[str, str]:
        try:
            return self.post(action, arguments)
        except urllib.error.HTTPError as error:
            is_retry_with_login = error.code == HTTP_UNAUTHORIZED and self.login is None
            if not is_retry_with_login:
                raise
        self.login = keyring_login()
        return self.post(action, arguments)

    def post(self, action: str, arguments: dict[str, str]) -> dict[str, str]:
        request = urllib.request.Request(
            BOX_URL,
            data=soap_request(action, arguments),
            headers={
                "Content-Type": 'text/xml; charset="utf-8"',
                "SoapAction": f"{SERVICE}#{action}",
            },
        )
        with self.opener().open(request, timeout=TIMEOUT_SECONDS) as response:
            return response_fields(response.read())

    def opener(self) -> urllib.request.OpenerDirector:
        if self.login is None:
            return urllib.request.build_opener()
        passwords = urllib.request.HTTPPasswordMgrWithDefaultRealm()
        passwords.add_password(None, BOX_URL, *self.login)
        return urllib.request.build_opener(urllib.request.HTTPDigestAuthHandler(passwords))


def known_hosts(box: Box) -> list[Host]:
    """Every device the box lists, with its name and MAC address"""
    count = int(box.call(COUNT_ACTION, {})["NewHostNumberOfEntries"])
    hosts: list[Host] = []
    for index in range(count):
        entry = box.call(ENTRY_ACTION, {"NewIndex": str(index)})
        hosts.append(Host(entry.get("NewHostName", ""), entry.get("NewMACAddress", "")))
    return hosts


def wake(name: str) -> Host:
    box = Box()
    try:
        host = find_host(known_hosts(box), name)
        if host is None:
            raise Fail(f"The box knows no device named {name} (Home Network > Network).")
        box.call(WAKE_ACTION, {"NewMACAddress": host.mac})
    except urllib.error.HTTPError as error:
        reason = upnp_error(error.read()) or f"HTTP {error.code}"
        raise Fail(f"The box refused: {reason}") from error
    except OSError as error:
        raise Fail(f"Can't reach {BOX_URL} (connected to the home network or its VPN?): {error}") from error
    return host


def main(args: list[str]) -> int:
    is_one_name = len(args) == 1 and not args[0].startswith("-")
    if not is_one_name:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        host = wake(args[0])
    except Fail as error:
        print(f"wake-pc: {error}", file=sys.stderr)
        return 1
    print(f"Waking {host.name}.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
