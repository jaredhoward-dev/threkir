"""Writes app_attest_fixture.ts: App Attest objects under a GENERATED test
CA chain (root P-384 -> intermediate P-384 -> credential P-256), shaped like
Apple's (decisions § 2671). A real device attestation cannot be produced
offline, so app_attest.test.ts checks the verifier against these, and checks
the pinned Apple root separately.

Regenerate: python3 gen_app_attest_fixture.py (needs `cryptography`).
"""

import base64
import datetime
import hashlib
import json
import pathlib
import struct

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

APP_ID = "TEAMID1234.com.threkir.app"
# The § 2670 request hash for handler.test.ts's run and track, as hex;
# clientDataHash is its bytes.
TRACK_SHA = hashlib.sha256(b'[{"lat":37.5,"lng":-77.5}]').hexdigest()
REQUEST_HASH = hashlib.sha256(
    ("threkir-run-attest-v1:5b000000-0000-4000-8000-000000000001:" + TRACK_SHA).encode()).hexdigest()
NOT_BEFORE = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
NOT_AFTER = datetime.datetime(2027, 1, 1, tzinfo=datetime.timezone.utc)
NONCE_OID = x509.ObjectIdentifier("1.2.840.113635.100.8.2")


def name(cn):
    return x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])


def cert(subject, issuer, pub, signer, digest, ca, extra=None, not_after=NOT_AFTER, ca_ext=True):
    b = (
        x509.CertificateBuilder()
        .subject_name(name(subject))
        .issuer_name(name(issuer))
        .public_key(pub)
        .serial_number(x509.random_serial_number())
        .not_valid_before(NOT_BEFORE)
        .not_valid_after(not_after)
    )
    if ca_ext:
        b = b.add_extension(x509.BasicConstraints(ca=ca, path_length=None), critical=True)
    if extra is not None:
        b = b.add_extension(extra, critical=False)
    return b.sign(signer, digest)


def der(c):
    return c.public_bytes(serialization.Encoding.DER)


def cbor_head(major, n):
    if n < 24:
        return bytes([(major << 5) | n])
    if n < 256:
        return bytes([(major << 5) | 24, n])
    if n < 65536:
        return bytes([(major << 5) | 25]) + struct.pack(">H", n)
    return bytes([(major << 5) | 26]) + struct.pack(">I", n)


def cbor(v):
    if isinstance(v, bytes):
        return cbor_head(2, len(v)) + v
    if isinstance(v, str):
        e = v.encode()
        return cbor_head(3, len(e)) + e
    if isinstance(v, list):
        return cbor_head(4, len(v)) + b"".join(cbor(x) for x in v)
    if isinstance(v, dict):
        return cbor_head(5, len(v)) + b"".join(cbor(k) + cbor(x) for k, x in v.items())
    raise TypeError(v)


def b64(b):
    return base64.b64encode(b).decode()


root_key = ec.generate_private_key(ec.SECP384R1())
inter_key = ec.generate_private_key(ec.SECP384R1())
root = cert("Test App Attestation Root CA", "Test App Attestation Root CA", root_key.public_key(), root_key,
            hashes.SHA384(), True)
inter = cert("Test App Attestation CA 1", "Test App Attestation Root CA", inter_key.public_key(), root_key,
             hashes.SHA384(), True)
client_data_hash = bytes.fromhex(REQUEST_HASH)
rp_id_hash = hashlib.sha256(APP_ID.encode()).digest()


def attestation(aaguid, leaf_signer=None, counter=0, leaf_not_after=NOT_AFTER, issuer=None):
    key = ec.generate_private_key(ec.SECP256R1())
    point = key.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    key_id = hashlib.sha256(point).digest()
    auth_data = rp_id_hash + bytes([0x40]) + struct.pack(">I", counter) + aaguid + struct.pack(">H", 32) + key_id
    nonce = hashlib.sha256(auth_data + client_data_hash).digest()
    ext = x509.UnrecognizedExtension(NONCE_OID, bytes([0x30, 0x24, 0xA1, 0x22, 0x04, 0x20]) + nonce)
    issuer_cert, issuer_key = issuer or (inter, inter_key)
    leaf = cert(key_id.hex(), "Test App Attestation CA 1", key.public_key(), leaf_signer or issuer_key, hashes.SHA256(),
                False, ext, not_after=leaf_not_after)
    obj = {"fmt": "apple-appattest", "attStmt": {"x5c": [der(leaf), der(issuer_cert)], "receipt": b"receipt"},
           "authData": auth_data}
    return key, b64(key_id), b64(cbor(obj))


def assertion(key, counter, cdh=client_data_hash):
    auth_data = rp_id_hash + bytes([0x00]) + struct.pack(">I", counter)
    nonce = hashlib.sha256(auth_data + cdh).digest()
    sig = key.sign(nonce, ec.ECDSA(hashes.SHA256()))
    return b64(cbor({"signature": sig, "authenticatorData": auth_data}))


prod_key, prod_key_id, prod_attestation = attestation(b"appattest" + bytes(7))
_, dev_key_id, dev_attestation = attestation(b"appattestdevelop")
# A leaf naming the real intermediate as issuer but signed by a stray key.
_, stray_key_id, stray_attestation = attestation(b"appattest" + bytes(7), leaf_signer=ec.generate_private_key(
    ec.SECP384R1()))
# A leaf whose notAfter passed a day before the tests' clock (2026-11-30T12Z).
_, expired_key_id, expired_attestation = attestation(
    b"appattest" + bytes(7), leaf_not_after=datetime.datetime(2026, 11, 29, 12, tzinfo=datetime.timezone.utc))
# An "intermediate" signed by the root under the CA's name, without cA = TRUE.
not_ca_key = ec.generate_private_key(ec.SECP384R1())
not_ca = cert("Test App Attestation CA 1", "Test App Attestation Root CA", not_ca_key.public_key(), root_key,
              hashes.SHA384(), False)
_, not_ca_key_id, not_ca_attestation = attestation(b"appattest" + bytes(7), issuer=(not_ca, not_ca_key))
# Otherwise valid, but the authData counter is not 0.
_, counter_key_id, counter_attestation = attestation(b"appattest" + bytes(7), counter=1)

out = {
    "appId": APP_ID,
    "requestHash": REQUEST_HASH,
    "rootPem": root.public_bytes(serialization.Encoding.PEM).decode(),
    "production": {"keyId": prod_key_id, "attestation": prod_attestation},
    "development": {"keyId": dev_key_id, "attestation": dev_attestation},
    "strayLeaf": {"keyId": stray_key_id, "attestation": stray_attestation},
    "nonzeroCounter": {"keyId": counter_key_id, "attestation": counter_attestation},
    "expiredLeaf": {"keyId": expired_key_id, "attestation": expired_attestation},
    "intermediateNotCa": {"keyId": not_ca_key_id, "attestation": not_ca_attestation},
    "assertions": {"counter1": assertion(prod_key, 1), "counter2": assertion(prod_key, 2)},
}
# A module rather than JSON, so the tests import it and need no --allow-read.
path = pathlib.Path(__file__).with_name("app_attest_fixture.ts")
path.write_text(
    "// Generated by gen_app_attest_fixture.py (decisions § 2671). A test CA, not Apple's.\n"
    "export const fixture = " + json.dumps(out, indent=2) + ";\n")
