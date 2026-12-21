# Contributing to SnapPDF

Thank you for helping make offline document tools accessible. SnapPDF processes users' files locally; preserve that privacy-first design.

## Get started

- Open an issue describing the problem or improvement; check existing issues first.
- Fork or branch from `main`; make a focused change. Use the pinned Flutter, JDK and Android SDK versions in [README](README.md#build).
- Run `flutter pub get`, `flutter analyze`, and `flutter test`. For native engine changes also run `cd android && ./gradlew :app:testDebugUnitTest`; run the relevant device/emulator tests where available.
- Open a pull request explaining the change, reproduction, tests run and limitations; do not describe unrun tests as passing.
- Keep UI strings understandable and keyboard/screen accessibility in mind. For PDF/security changes test edge cases using synthetic fixtures.

## Privacy and security

Do not attach personal PDFs, photos, identifiers, signing keys, secrets, or logs containing private content. Use invented or anonymized reproductions. Report suspected security vulnerabilities via [SECURITY.md](SECURITY.md), not a public issue.

Contributions are licensed under the project's [MIT License](LICENSE) unless otherwise stated. Only submit work you have the right to contribute. Third-party dependencies retain their own license terms; document new dependencies in [docs/LICENSES.md](docs/LICENSES.md).
