/*
 * Copyright (c) 2026, Albert Moky. All rights reserved.
 * Use of this source code is governed by a MIT-style license
 * that can be found in the LICENSE file.
 */
import 'dart:convert';
import 'dart:typed_data';

/// UTF-8 helper for example payloads.
///
/// Kept in `example/` on purpose: the SDK itself does not need a coding
/// utility layer, but the examples and tests share this small helper.
class UTF8 {
  UTF8._();

  /// Encodes [string] to UTF-8 bytes.
  static Uint8List encode(String string) {
    return Uint8List.fromList(utf8.encode(string));
  }

  /// Decodes UTF-8 [data], or `null` when it is not valid UTF-8.
  static String? decode(List<int> data) {
    try {
      return utf8.decode(data);
    } on FormatException {
      return null;
    }
  }
}
