name: Build APK
on:
  workflow_dispatch:
  push:
    branches: [main]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
      - uses: subosito/flutter-action@v2
        with:
          channel: stable
      - run: flutter create --org com.edituygulamasi .
      - run: sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 24/; s/minSdkVersion flutter.minSdkVersion/minSdkVersion 24/' android/app/build.gradle*
      - run: flutter pub get
      - name: Kutuphane compileSdk duzeltmesi
        run: |
          find "${PUB_CACHE:-$HOME/.pub-cache}" -path '*/android/build.gradle' -exec sed -i -E 's/compileSdk(Version)?[ =]+[0-9]+/compileSdk 36/' {} +
          find "${PUB_CACHE:-$HOME/.pub-cache}" -path '*/android/build.gradle.kts' -exec sed -i -E 's/compileSdk(Version)?[ =]+[0-9]+/compileSdk = 36/' {} +
      - run: flutter build apk --release --no-shrink --target-platform android-arm64
      - uses: actions/upload-artifact@v4
        with:
          name: edit-app-apk
          path: build/app/outputs/flutter-apk/app-release.apk
