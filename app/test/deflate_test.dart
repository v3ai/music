import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter_test/flutter_test.dart';

void main() {
  // the web app packs and unpacks playlist links with package:archive, the apps with
  // dart:io: each must read the other's
  test('links packed by the web app and the apps read the same', () {
    final text = utf8.encode(jsonEncode({'n': 'Road trip ✓', 't': List.generate(200, (i) => ['id$i', 'Song $i', 'Artist', 200 + i])}));
    final web = zip.Deflate(text, level: 9).getBytes();
    final app = ZLibEncoder(raw: true, level: 9).convert(text);
    expect(ZLibDecoder(raw: true).convert(web), text);
    expect(zip.Inflate(app).getBytes(), text);
  });
}
