# Android gallery capture provenance

Product source: a5efaa36f4f6b6b0d334ef2975fe6efaf4e2e177, version 1.0.1+8006. The earlier Home/Tools capture build b3b7d9f differs only in docs/qa-premium-ledger.md; no application code changed. This capture-only integration test adds no product behavior.

Dedicated SnapPDF_QA Android emulator, 1080 × 2340 pixels at 440 dpi. Run gallery-20261221c (2026-12-21, IST):

```sh
flutter test integration_test/gallery_workflows_test.dart --no-pub --no-uninstall --reporter expanded -d emulator-5554 --dart-define=SNAPPDF_GALLERY_RUN=gallery-20261221c
```

The test file passed targeted Dart analysis and formatting. Build: 72.6 seconds; tests: 3 passed, 0 failed, 0 skipped, approximately 21 seconds. A preceding successful run generated screenshots but Flutter's default post-test uninstall removed the device directory; this retained run corrected that extraction limitation. The configured test app used actual widgets and native PDF processing, with isolated synthetic library inputs passed through route arguments (Android SAF picker not exercised). Original synthetic input byte hashes were verified unchanged. Flutter integration binding returned genuine app PNG bytes. Host readback independently verified PNG hashes/dimensions/nonblank content, PDF page counts/text/order with pdfinfo/pdftotext, and output SHA-256 values against captured receipts.

| Screenshot | SHA-256 | Verified workflow |
|---|---|---|
| 08-viewer.png | 8cc0a2b0da7bab732392ca1e361a39f640145143f25d33d45f4cdfb4b4caa6a0 | Search workflow 1/1, page navigation 1→2→1 |
| 04-merge.png | 76551880df2ee54d8d0b77ca77b64d831641bc99ed9f37ed43f4bbda053844b0 | 4 pages in requested order |
| 03-annotate.png | 5d79e65f5f1fb97908a804270f582214178fa790974b51e8b0db5895e9f205 | APPROVED stamp preview, successful output subsequently verified |
| 03-annotate-result.png | aa058afc9a1df4ed4c33ae052d7c43c3a64d178ed6b60f99ce3727d82ce4a034 | 3 source pages, APPROVED stamp extracted from the output |

Output PDFs: merge SHA-256 96ba329120b5f5688dac078683371116ea5b12dd14b3eb77f29e35d947153995 (5970 bytes; PROJECT REVIEW, FEEDBACK, FINAL CHECKLIST, PROJECT SUMMARY); annotation SHA-256 4b92869f4e6ab9283cb39590b7e10fd738258c8fb806b58c0cd6f9c512aceac1 (9262 bytes, 3 distinct original page markers plus APPROVED). Original design fixture SHA-256 b0e41c543a1af7f1f01f1810992c111b07a6d25e5e694e841eaa18499d6d975d; summary fixture SHA-256 3b89d59dc0e4c17ea6874d1c2b6851f1bea55e40f418e7da35677d991bcf2f04. Test APK SHA-256 f7ba5be11f4e12b6b096f8e919425aac837d56aa0c9c84dd3307c4437d9c561c.

This is development-build screenshot evidence, not a production release, physical-device certification, SAF/share/print verification, extraction of user documents, or comprehensive tool coverage. Scanner, compression, organizer and encryption screenshots were not captured in this run. No production changes or release.
