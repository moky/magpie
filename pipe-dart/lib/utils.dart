/// Utility layer: config, coding, crypto and payload helpers.
///
/// Import this for:
///   * [Config] - the client-side timing knobs (heartbeat/handshake
///     intervals, pending-queue bound), keyed by the server's
///     terminology;
///   * [Enigma] / [HkdfEnc] - the encrypted handshake, deriving the
///     AES-256 key from the ikm with HKDF-SHA256 ([HkdfSha256]) and
///     encrypting with AES-256-GCM;
///   * [registerHmacSha256] - registers the HMAC-SHA256 implementation
///     required by `sign()` / `verify()`;
///   * [PayloadMixIn] - JSON encode/decode and the handshake payload
///     padding.
library;

export 'src/utils/coding.dart';   // JSONMap / UTF8 / Base64
export 'src/utils/config.dart';   // Config
export 'src/utils/enigma.dart';   // Enigma / HkdfEnc
export 'src/utils/hkdf.dart';     // HkdfCipher / HkdfSha256
export 'src/utils/hmac.dart';     // registerHmacSha256
export 'src/utils/payload.dart';  // PayloadMixIn
