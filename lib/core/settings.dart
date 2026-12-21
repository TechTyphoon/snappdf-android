import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.defaultJpegQuality = 88,
    this.authorName = '',
    this.ocrScript = 'latin',
    this.stripPdfMetadata = true,
    this.onboarded = false,
  });

  final ThemeMode themeMode;
  final int defaultJpegQuality;

  /// Written into annotations as the author, if set.
  final String authorName;

  /// Default OCR script: latin or devanagari.
  final String ocrScript;

  /// Remove PDF metadata when compressing.
  final bool stripPdfMetadata;
  final bool onboarded;

  AppSettings copyWith({
    ThemeMode? themeMode,
    int? defaultJpegQuality,
    String? authorName,
    String? ocrScript,
    bool? stripPdfMetadata,
    bool? onboarded,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    defaultJpegQuality: defaultJpegQuality ?? this.defaultJpegQuality,
    authorName: authorName ?? this.authorName,
    ocrScript: ocrScript ?? this.ocrScript,
    stripPdfMetadata: stripPdfMetadata ?? this.stripPdfMetadata,
    onboarded: onboarded ?? this.onboarded,
  );

  Map<String, Object?> toJson() => {
    'themeMode': themeMode.name,
    'defaultJpegQuality': defaultJpegQuality,
    'authorName': authorName,
    'ocrScript': ocrScript,
    'stripPdfMetadata': stripPdfMetadata,
    'onboarded': onboarded,
  };

  factory AppSettings.fromJson(Map<String, Object?> j) {
    final quality = j['defaultJpegQuality'];
    final author = j['authorName'];
    final script = j['ocrScript'];
    final strip = j['stripPdfMetadata'];
    final onboarded = j['onboarded'];
    return AppSettings(
      themeMode: ThemeMode.values.asNameMap()[j['themeMode']] ?? ThemeMode.system,
      defaultJpegQuality: quality is int ? quality.clamp(10, 100) : 88,
      authorName: author is String ? author : '',
      ocrScript: script == 'devanagari' ? 'devanagari' : 'latin',
      stripPdfMetadata: strip is bool ? strip : true,
      onboarded: onboarded is bool ? onboarded : false,
    );
  }
}

/// JSON file persistence with atomic replace.
class JsonFileStore {
  JsonFileStore(this.file);
  final File file;
  Future<void> _pending = Future<void>.value();

  Future<Map<String, Object?>?> read() async {
    await _pending;
    try {
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? decoded.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> write(Map<String, Object?> data) {
    // Snapshot now, so later changes cannot mutate an earlier queued write.
    final encoded = jsonEncode(data);
    final operation = _pending.then((_) async {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(file.path);
    });
    _pending = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }
}
