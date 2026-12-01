/// iOS App Attest verification for `run-attest` (issue #1455, decisions
/// § 2671). Pure: no network, no database. The key store, the trusted root and
/// the clock are injected, so `app_attest.test.ts` drives every branch with a
/// generated test CA chain.
///
/// The client data hash is the § 2670 request hash as raw bytes:
///   clientDataHash = hexDecode(requestHash)
/// so an attestation or assertion vouches for exactly the bytes the Play
/// Integrity token would (lib.ts holds the hash contract).
///
/// Flow (Apple, "Validating apps that connect to your server",
/// https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server):
///   - the first run a key vouches for carries the key's ATTESTATION object:
///     the x5c chain must reach Apple's App Attest root, the leaf's nonce
///     extension must equal SHA-256(authData || clientDataHash), the key id
///     must be SHA-256 of the leaf's public key, the RP ID hash must be
///     SHA-256 of our App ID, the counter 0 and the AAGUID the environment we
///     accept. A pass registers the key's public key and counter;
///   - every later run carries an ASSERTION: an ECDSA P-256 signature, by the
///     registered key, over nonce = SHA-256(authData || clientDataHash), with
///     the same RP ID hash and a counter above the stored one (replay).
/// The attestation receipt (fraud metric) is not used.

/// Apple App Attestation Root CA, from
/// https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem
/// (SHA-256 fingerprint 1C:B9:82:3B:A2:8B:A6:AD:2D:33:A0:06:94:1D:E2:AE:4F:51:
/// 3E:F1:D4:E8:31:B9:F7:E0:FA:7B:62:42:C9:32; valid to 2045-03-15).
export const APPLE_APP_ATTEST_ROOT_PEM = `-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----`;

/// Not a secret: `<Team ID>.<bundle id>`, e.g. `ABCDE12345.com.threkir.app`.
/// Unset, App Attest requests answer 503 not_configured.
export const APP_ID_ENV = 'APP_ATTEST_APP_ID';
/// `true` also accepts keys from the development App Attest environment
/// (Xcode-signed builds). Off by default: only App Store / TestFlight keys.
export const ALLOW_DEVELOPMENT_ENV = 'APP_ATTEST_ALLOW_DEVELOPMENT';

const NONCE_EXTENSION_OID = '1.2.840.113635.100.8.2';
const AAGUID_PRODUCTION = new Uint8Array([0x61, 0x70, 0x70, 0x61, 0x74, 0x74, 0x65, 0x73, 0x74, 0, 0, 0, 0, 0, 0, 0]);
const AAGUID_DEVELOPMENT = new TextEncoder().encode('appattestdevelop');

export type AppAttestKind = 'attestation' | 'assertion';
export type AppAttestEnvironment = 'production' | 'development';

export type AppAttestFailReason =
  | 'malformed'
  | 'certificate_chain'
  | 'nonce_mismatch'
  | 'key_id_mismatch'
  | 'app_id_mismatch'
  | 'counter'
  | 'environment'
  | 'signature'
  | 'key_taken';

// ─── bytes ─────────────────────────────────────────────────────────────────

export function b64ToBytes(s: string): Uint8Array<ArrayBuffer> {
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/').replace(/\s+/g, ''));
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function bytesToB64(bytes: Uint8Array): string {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

/// The key id as Apple encodes it: canonical base64 of 32 bytes. `atob` also
/// accepts non-canonical spellings of the same bytes (unused low bits in the
/// last character), which would let one key register under several ids.
export function isCanonicalKeyId(keyId: string): boolean {
  try {
    const bytes = b64ToBytes(keyId);
    return bytes.length === 32 && bytesToB64(bytes) === keyId;
  } catch {
    return false;
  }
}

export function hexToBytes(hex: string): Uint8Array<ArrayBuffer> {
  if (!/^(?:[0-9a-f]{2})*$/i.test(hex)) throw new Error('bad hex');
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return out;
}

function concat(...parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) {
    out.set(p, o);
    o += p.length;
  }
  return out;
}

function equal(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i];
  return d === 0;
}

async function sha256(bytes: Uint8Array): Promise<Uint8Array<ArrayBuffer>> {
  return new Uint8Array(await crypto.subtle.digest('SHA-256', concat(bytes)));
}

// ─── CBOR (RFC 8949), the subset an App Attest object uses ─────────────────

export type Cbor = number | string | boolean | null | Uint8Array | Cbor[] | Map<Cbor, Cbor>;

export function decodeCbor(bytes: Uint8Array): Cbor {
  let off = 0;
  const need = (n: number) => {
    if (off + n > bytes.length) throw new Error('cbor: truncated');
  };
  const readLen = (info: number): number => {
    if (info < 24) return info;
    const n = info === 24 ? 1 : info === 25 ? 2 : info === 26 ? 4 : 0;
    if (n === 0) throw new Error('cbor: unsupported length');
    need(n);
    let v = 0;
    for (let i = 0; i < n; i++) v = v * 256 + bytes[off++];
    return v;
  };
  const item = (depth: number): Cbor => {
    if (depth > 16) throw new Error('cbor: too deep');
    need(1);
    const ib = bytes[off++];
    const major = ib >> 5;
    const info = ib & 0x1f;
    switch (major) {
      case 0:
        return readLen(info);
      case 1:
        return -1 - readLen(info);
      case 2: {
        const n = readLen(info);
        need(n);
        const v = bytes.slice(off, off + n);
        off += n;
        return v;
      }
      case 3: {
        const n = readLen(info);
        need(n);
        const v = new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(off, off + n));
        off += n;
        return v;
      }
      case 4: {
        const n = readLen(info);
        const a: Cbor[] = [];
        for (let i = 0; i < n; i++) a.push(item(depth + 1));
        return a;
      }
      case 5: {
        const n = readLen(info);
        const m = new Map<Cbor, Cbor>();
        for (let i = 0; i < n; i++) {
          const k = item(depth + 1);
          m.set(k, item(depth + 1));
        }
        return m;
      }
      case 7:
        if (info === 20) return false;
        if (info === 21) return true;
        if (info === 22) return null;
        throw new Error('cbor: unsupported simple value');
      default:
        throw new Error('cbor: unsupported major type');
    }
  };
  const v = item(0);
  if (off !== bytes.length) throw new Error('cbor: trailing bytes');
  return v;
}

// ─── DER / X.509, just enough to check a two-certificate ECDSA chain ───────

interface Tlv {
  tag: number;
  /// The whole element, header included.
  raw: Uint8Array;
  value: Uint8Array;
}

function readTlv(buf: Uint8Array, start: number): Tlv & { end: number } {
  if (start + 2 > buf.length) throw new Error('der: truncated');
  const tag = buf[start];
  let len = buf[start + 1];
  let hdr = 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    if (n === 0 || n > 3) throw new Error('der: bad length');
    if (start + 2 + n > buf.length) throw new Error('der: truncated');
    len = 0;
    for (let i = 0; i < n; i++) len = len * 256 + buf[start + 2 + i];
    hdr += n;
  }
  const end = start + hdr + len;
  if (end > buf.length) throw new Error('der: truncated');
  return { tag, raw: buf.subarray(start, end), value: buf.subarray(start + hdr, end), end };
}

function children(t: Tlv): Tlv[] {
  const out: Tlv[] = [];
  let off = 0;
  while (off < t.value.length) {
    const c = readTlv(t.value, off);
    out.push(c);
    off = c.end;
  }
  return out;
}

function oidString(v: Uint8Array): string {
  const parts: number[] = [Math.floor(v[0] / 40), v[0] % 40];
  let acc = 0;
  for (let i = 1; i < v.length; i++) {
    acc = acc * 128 + (v[i] & 0x7f);
    if (!(v[i] & 0x80)) {
      parts.push(acc);
      acc = 0;
    }
  }
  return parts.join('.');
}

function derTime(t: Tlv): number {
  const s = new TextDecoder().decode(t.value);
  const m = t.tag === 0x17
    ? /^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(s)
    : /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(s);
  if (!m) throw new Error('der: bad time');
  let year = Number(m[1]);
  if (t.tag === 0x17) year += year < 50 ? 2000 : 1900;
  return Date.UTC(year, Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), Number(m[6]));
}

const SIG_HASH: Record<string, string> = {
  '1.2.840.10045.4.3.2': 'SHA-256',
  '1.2.840.10045.4.3.3': 'SHA-384',
};
const CURVES: Record<string, { name: string; size: number }> = {
  '1.2.840.10045.3.1.7': { name: 'P-256', size: 32 },
  '1.3.132.0.34': { name: 'P-384', size: 48 },
};

export interface Certificate {
  tbs: Uint8Array;
  sigHash: string;
  signature: Uint8Array;
  issuer: Uint8Array;
  subject: Uint8Array;
  notBefore: number;
  notAfter: number;
  /// SubjectPublicKeyInfo DER, importable as `spki`.
  spki: Uint8Array;
  curve: { name: string; size: number };
  /// The raw public key point (0x04 || X || Y).
  publicKey: Uint8Array;
  /// Extension OID → the extnValue OCTET STRING's contents.
  extensions: Map<string, Uint8Array>;
}

export function parseCertificate(der: Uint8Array): Certificate {
  const cert = readTlv(der, 0);
  if (cert.end !== der.length) throw new Error('x509: trailing bytes');
  const [tbsT, algT, sigT] = children(cert);
  if (!tbsT || !algT || !sigT || sigT.tag !== 0x03) throw new Error('x509: bad certificate');
  const sigHash = SIG_HASH[oidString(children(algT)[0].value)];
  if (!sigHash) throw new Error('x509: unsupported signature algorithm');
  const tbs = children(tbsT);
  let i = tbs[0].tag === 0xa0 ? 1 : 0;
  i++; // serial
  i++; // signature algorithm
  const issuer = tbs[i++];
  const validity = children(tbs[i++]);
  const subject = tbs[i++];
  const spkiT = tbs[i++];
  const [spkiAlg, spkiKey] = children(spkiT);
  const algParts = children(spkiAlg);
  if (oidString(algParts[0].value) !== '1.2.840.10045.2.1') throw new Error('x509: not an EC key');
  const curve = CURVES[oidString(algParts[1].value)];
  if (!curve) throw new Error('x509: unsupported curve');
  const extensions = new Map<string, Uint8Array>();
  for (; i < tbs.length; i++) {
    if (tbs[i].tag !== 0xa3) continue;
    for (const ext of children(children(tbs[i])[0])) {
      const parts = children(ext);
      extensions.set(oidString(parts[0].value), parts[parts.length - 1].value);
    }
  }
  return {
    tbs: tbsT.raw,
    sigHash,
    signature: sigT.value.subarray(1),
    issuer: issuer.raw,
    subject: subject.raw,
    notBefore: derTime(validity[0]),
    notAfter: derTime(validity[1]),
    spki: spkiT.raw,
    curve,
    publicKey: spkiKey.value.subarray(1),
    extensions,
  };
}

export function pemToDer(pem: string): Uint8Array<ArrayBuffer> {
  return b64ToBytes(pem.replace(/-----(BEGIN|END) CERTIFICATE-----/g, ''));
}

/// DER ECDSA-Sig-Value → the fixed-width r || s WebCrypto verifies.
export function derSignatureToRaw(sig: Uint8Array, size: number): Uint8Array<ArrayBuffer> {
  const seq = readTlv(sig, 0);
  const [r, s] = children(seq);
  if (!r || !s || r.tag !== 0x02 || s.tag !== 0x02) throw new Error('der: bad signature');
  const fit = (v: Uint8Array) => {
    let x = v;
    while (x.length > size && x[0] === 0) x = x.subarray(1);
    if (x.length > size) throw new Error('der: bad signature');
    const out = new Uint8Array(size);
    out.set(x, size - x.length);
    return out;
  };
  return concat(fit(r.value), fit(s.value));
}

async function verifyEcdsa(
  spki: Uint8Array,
  curve: { name: string; size: number },
  hash: string,
  derSig: Uint8Array,
  data: Uint8Array,
): Promise<boolean> {
  try {
    const key = await crypto.subtle.importKey('spki', concat(spki), { name: 'ECDSA', namedCurve: curve.name }, false, [
      'verify',
    ]);
    return await crypto.subtle.verify(
      { name: 'ECDSA', hash },
      key,
      derSignatureToRaw(derSig, curve.size),
      concat(data),
    );
  } catch {
    return false;
  }
}

/// True when `cert` was issued and signed by `issuer` and both are inside
/// their validity at `nowMs`.
/// How long after its notAfter a CREDENTIAL certificate still verifies. The
/// phone attests at upload time, but a delivery can be slow and the device's
/// clock is not ours; Apple's credential certificates are short-lived, so a
/// strict check at receipt could refuse a fresh attestation that crossed its
/// notAfter in flight. Seven days bounds that, and only for the leaf: the
/// intermediate and the root are checked strictly (decisions § 2671).
export const LEAF_EXPIRY_GRACE_MS = 7 * 24 * 60 * 60 * 1000;

const BASIC_CONSTRAINTS_OID = '2.5.29.19';

/// True when the certificate's basicConstraints says cA = TRUE.
export function isCa(cert: Certificate): boolean {
  const ext = cert.extensions.get(BASIC_CONSTRAINTS_OID);
  if (!ext) return false;
  try {
    const first = children(readTlv(ext, 0))[0];
    return !!first && first.tag === 0x01 && first.value.length === 1 && first.value[0] !== 0;
  } catch {
    return false;
  }
}

function within(c: Certificate, nowMs: number, graceAfterMs: number): boolean {
  return nowMs >= c.notBefore && nowMs <= c.notAfter + graceAfterMs;
}

/// True when `cert` was issued and signed by `issuer`, the issuer is a CA,
/// and both are inside their validity at `nowMs` (the cert itself with
/// `certGraceMs` past its notAfter).
async function issuedBy(cert: Certificate, issuer: Certificate, nowMs: number, certGraceMs = 0): Promise<boolean> {
  if (!equal(cert.issuer, issuer.subject)) return false;
  if (!isCa(issuer)) return false;
  if (!within(cert, nowMs, certGraceMs) || !within(issuer, nowMs, 0)) return false;
  return verifyEcdsa(issuer.spki, issuer.curve, cert.sigHash, cert.signature, cert.tbs);
}

// ─── authenticator data ───────────────────────────────────────────────────

export interface AuthData {
  rpIdHash: Uint8Array;
  counter: number;
  aaguid: Uint8Array | null;
  credentialId: Uint8Array | null;
}

export function parseAuthData(a: Uint8Array, attested: boolean): AuthData {
  if (a.length < 37) throw new Error('authData: short');
  const counter = ((a[33] << 24) >>> 0) + (a[34] << 16) + (a[35] << 8) + a[36];
  if (!attested) return { rpIdHash: a.subarray(0, 32), counter, aaguid: null, credentialId: null };
  if (a.length < 55) throw new Error('authData: short');
  const credLen = (a[53] << 8) + a[54];
  if (a.length < 55 + credLen) throw new Error('authData: short');
  return {
    rpIdHash: a.subarray(0, 32),
    counter,
    aaguid: a.subarray(37, 53),
    credentialId: a.subarray(55, 55 + credLen),
  };
}

// ─── the two checks ───────────────────────────────────────────────────────

export interface AppAttestConfig {
  appId: string;
  allowDevelopment: boolean;
  /// The trusted root, DER. Apple's in production; a test root in tests.
  rootDer: Uint8Array;
}

export interface AttestationResult {
  reasons: AppAttestFailReason[];
  environment: AppAttestEnvironment | null;
  /// The attested key's SubjectPublicKeyInfo, base64, to register on a pass.
  publicKeySpki: string | null;
  counter: number;
}

function cborGet(m: Cbor, key: string): Cbor | undefined {
  return m instanceof Map ? m.get(key) : undefined;
}

function bytesOf(v: Cbor | undefined): Uint8Array | null {
  return v instanceof Uint8Array ? v : null;
}

/// Verify an attestation object (base64 CBOR) for `keyId` over
/// `clientDataHash`. Never throws: a malformed object is a reason.
export async function verifyAttestation(
  objectB64: string,
  keyId: string,
  clientDataHash: Uint8Array,
  cfg: AppAttestConfig,
  nowMs: number,
): Promise<AttestationResult> {
  const fail = (...reasons: AppAttestFailReason[]): AttestationResult => ({
    reasons,
    environment: null,
    publicKeySpki: null,
    counter: 0,
  });
  let obj: Cbor;
  let leaf: Certificate;
  let inter: Certificate;
  let root: Certificate;
  let authData: Uint8Array;
  let auth: AuthData;
  try {
    obj = decodeCbor(b64ToBytes(objectB64));
    if (cborGet(obj, 'fmt') !== 'apple-appattest') return fail('malformed');
    const x5c = cborGet(cborGet(obj, 'attStmt') ?? null, 'x5c');
    const ad = bytesOf(cborGet(obj, 'authData'));
    if (!Array.isArray(x5c) || x5c.length !== 2 || !ad) return fail('malformed');
    const [l, i] = x5c.map((c) => bytesOf(c));
    if (!l || !i) return fail('malformed');
    leaf = parseCertificate(l);
    inter = parseCertificate(i);
    root = parseCertificate(cfg.rootDer);
    authData = ad;
    auth = parseAuthData(ad, true);
  } catch {
    return fail('malformed');
  }

  const reasons: AppAttestFailReason[] = [];
  if (!(await issuedBy(inter, root, nowMs)) || !(await issuedBy(leaf, inter, nowMs, LEAF_EXPIRY_GRACE_MS))) {
    reasons.push('certificate_chain');
  }

  const nonce = await sha256(concat(authData, clientDataHash));
  let certNonce: Uint8Array | null = null;
  const ext = leaf.extensions.get(NONCE_EXTENSION_OID);
  try {
    // SEQUENCE { [1] EXPLICIT OCTET STRING nonce }
    if (ext) certNonce = children(children(readTlv(ext, 0))[0])[0].value;
  } catch {
    certNonce = null;
  }
  if (!certNonce || !equal(certNonce, nonce)) reasons.push('nonce_mismatch');

  let keyIdBytes: Uint8Array;
  try {
    keyIdBytes = b64ToBytes(keyId);
  } catch {
    keyIdBytes = new Uint8Array();
  }
  const pubHash = await sha256(leaf.publicKey);
  if (
    leaf.curve.name !== 'P-256' || !equal(pubHash, keyIdBytes) || !auth.credentialId ||
    !equal(auth.credentialId, keyIdBytes)
  ) {
    reasons.push('key_id_mismatch');
  }

  if (!equal(auth.rpIdHash, await sha256(new TextEncoder().encode(cfg.appId)))) reasons.push('app_id_mismatch');
  if (auth.counter !== 0) reasons.push('counter');

  let environment: AppAttestEnvironment | null = null;
  if (auth.aaguid && equal(auth.aaguid, AAGUID_PRODUCTION)) environment = 'production';
  else if (auth.aaguid && equal(auth.aaguid, AAGUID_DEVELOPMENT)) environment = 'development';
  if (!environment || (environment === 'development' && !cfg.allowDevelopment)) reasons.push('environment');

  return {
    reasons,
    environment,
    publicKeySpki: reasons.length === 0 ? bytesToB64(leaf.spki) : null,
    counter: auth.counter,
  };
}

export interface AssertionResult {
  reasons: AppAttestFailReason[];
  counter: number;
}

/// Verify an assertion (base64 CBOR) by a registered key over
/// `clientDataHash`. Never throws.
export async function verifyAssertion(
  assertionB64: string,
  publicKeySpki: string,
  storedCounter: number,
  clientDataHash: Uint8Array,
  appId: string,
): Promise<AssertionResult> {
  let signature: Uint8Array | null;
  let authData: Uint8Array | null;
  let auth: AuthData;
  let spki: Uint8Array;
  try {
    const obj = decodeCbor(b64ToBytes(assertionB64));
    signature = bytesOf(cborGet(obj, 'signature'));
    authData = bytesOf(cborGet(obj, 'authenticatorData'));
    if (!signature || !authData) return { reasons: ['malformed'], counter: 0 };
    auth = parseAuthData(authData, false);
    spki = b64ToBytes(publicKeySpki);
  } catch {
    return { reasons: ['malformed'], counter: 0 };
  }
  const reasons: AppAttestFailReason[] = [];
  const nonce = await sha256(concat(authData, clientDataHash));
  // The key signs nonce with ECDSA-SHA256, so the verified message is nonce.
  if (!(await verifyEcdsa(spki, CURVES['1.2.840.10045.3.1.7'], 'SHA-256', signature, nonce))) {
    reasons.push('signature');
  }
  if (!equal(auth.rpIdHash, await sha256(new TextEncoder().encode(appId)))) reasons.push('app_id_mismatch');
  if (auth.counter <= storedCounter) reasons.push('counter');
  return { reasons, counter: auth.counter };
}
