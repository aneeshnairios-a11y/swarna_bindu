# gold_scheme

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Payment builds

HDFC bank-testing APKs can enable the small/custom payment amount controls with:

```sh
flutter build apk --release --dart-define=HDFC_UAT_AMOUNT_OVERRIDE=true
```

For Play Store builds, omit `HDFC_UAT_AMOUNT_OVERRIDE` (it defaults to `false`):

```sh
flutter build appbundle --release
```

Both release builds require the existing release keystore configured locally in
`android/key.properties`.
