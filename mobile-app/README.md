# ShowMitra mobile app (Android + iOS)

This folder is a Capacitor app shell for the existing ShowMitra static website. It keeps the current HTML pages and Supabase client code; it does not replace the live website or create a second database.

## Requirements

- Node.js 20 or newer
- Android builds: Android Studio and the Android SDK
- iOS builds: macOS with Xcode (iOS builds cannot be produced on Windows)

## First-time setup

From this folder:

```bash
npm install
npm run build:web
npx cap add android
npx cap add ios
npx cap sync
```

You can skip `npx cap add ios` on a non-Mac computer and add the iOS platform later on a Mac.

## Open the native projects

```bash
npm run android:open
npm run ios:open
```

Run `npm run sync` after changing website HTML, JavaScript, CSS, or assets. The copy script transfers the website's root HTML/JS/CSS/text/XML files and the `assets`, `api`, `data`, and `supabase` folders into the native app's local web bundle.

## Important before store submission

This is the initial packaging foundation, not a store-ready release. Test all customer, organizer, admin, login, OTP, checkout, payment, and QR-ticket flows inside the native WebView. Verify redirects, file uploads, downloads, external links, payment-provider return URLs, and authentication email links. Add and test appropriate native app features (for example, push notifications and native sharing) and prepare store screenshots, privacy disclosures, support details, and app icons before submitting.

Never put a Supabase service-role key or payment secret in the mobile app. Only public client keys may be shipped in the app; privileged operations must stay on a trusted server/edge function.
