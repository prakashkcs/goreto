# Goreto - Nepali Dating App: store listing pack (Google Play + App Store)

Copy these into Play Console and App Store Connect. The reviewer login is **not** in this file; it is given to you separately. Paste it only into the review-notes fields.

- **App name on Google Play:** Goreto - Nepali Dating App (exactly as the Play listing shows it)
- **App name on the App Store:** Goreto Nepali Dating App (as set in App Store Connect)
  - https://goreto.org/child-safety must name the app exactly as the Play listing does ("Goreto - Nepali Dating App"). Google rejects the Child Safety declaration if the two differ. If the Play name ever changes, change that page the same day.
- **Developer name:** Goreto
- **Android package / iOS bundle ID:** `com.nex.ekloapp`
- **Version:** 1.1.0 (Android versionCode 11)
- **Category:** Dating (Play) · Social Networking, secondary Lifestyle (Apple)
- **Contact email:** use the support address you check daily (both stores show it publicly)

**Links:**
- Website: https://goreto.org
- Privacy policy: https://goreto.org/privacy
- Terms of use (EULA): https://goreto.org/terms
- Community guidelines: https://goreto.org/community-guidelines
- Child safety standards: https://goreto.org/child-safety
- Delete account (web): https://goreto.org/delete-account

---

## Listing text

**Short description (Play, max 80):**
Meet Nepali singles near you. Chat, video call, go live and share short videos.

**Subtitle (Apple, max 30):**
Meet Nepali singles nearby

**Promotional text (Apple, max 170):**
Meet new people near you, send a proposal, chat and video call. Watch short videos made for you, go live and send gifts. Adults 18+ only.

**Full description (both stores):**

Goreto - Nepali Dating App is a place for Nepali adults (18+) to meet new people, make friends and find a match, with short videos, live streams and chat.

**Watch videos made for you.** The For You feed learns what you enjoy: the creators, sounds and topics you watch to the end. Tap "Not Interested" and you see less of it.

**Create and grow.** Record or upload videos and photos, add music and filters, and post. Every new post is first shown to a small audience. Posts that people watch, share and save reach more people. Creator Insights shows your views, watch time, where viewers came from, and the best time and length for your posts.

**Go live.** Stream to your followers, invite guests, and receive gifts.

**Meet people and find a match.** Discover people near you while you use the app, send a proposal, and start chatting when they accept. Your exact location is never shown to others, and you can turn nearby discovery off anytime.

**Chat and call.** Send messages, voice notes, and make audio and video calls.

**Coins and gifts.** Buy coins in the app to send gifts to creators you love. Creators can subscribe-lock content for their fans.

**Safe by design.**
- Report any post, comment or user.
- Block anyone.
- Reports are reviewed by our team within 24 hours.
- Delete your account anytime from Settings.

**Keywords (Apple, max 100, comma separated):**
nepal,nepali,dating,meet,match,friends,nearby,short video,live,video chat,reels

---

## Graphics

**Play:**
- App icon 512×512: `assets/images/goreto_playstore_icon_512.png`
- Feature graphic 1024×500: `store_assets/feature_graphic.png`
- Phone screenshots: 2–8, portrait, at least 1080 px wide. Take them on any Android phone: Home feed, Reels, Live, Creator Insights, Chat, Profile.

**Apple:**
- 6.9" iPhone screenshots (1320×2868 or 1290×2796): 3–10.
- Take them on an iPhone 15/16 Pro Max, or in the Xcode simulator on Codemagic or a Mac.
- iPad screenshots are not needed (the app is iPhone only).

---

## In-app products (create in BOTH consoles)

Consumable products. The IDs must match exactly (`lib/services/store_billing_service.dart`):

| Product ID   | Coins | Suggested name |
|--------------|-------|----------------|
| `coins_100`  | 100   | 100 Coins      |
| `coins_500`  | 500   | 500 Coins      |
| `coins_1000` | 1000  | 1,000 Coins    |
| `coins_5000` | 5000  | 5,000 Coins    |

- **Apple:** add a review screenshot of the coin sheet (Wallet → Deposit) for each product, and attach all 4 to version 1.1.0 before you submit.
- **Play:** the products can only be created after a first AAB has been uploaded to any track.

---

## Google Play Console answers

### App content
- **Privacy policy:** https://goreto.org/privacy
- **Ads:** **No**, the app does not contain ads.
- **App access:** Some functionality is restricted → add the reviewer login (email + password) with the note: "Log in with email and password on the first screen. Guest mode also works without login."
- **Target audience:** 18 and over.
- **Content rating questionnaire (IARC):** Category: Social or communication (dating). Answer **Yes** to:
  - users can interact / exchange content
  - shares user location with other users (approximate distance only)
  - digital purchases (coins)
  - user-generated content, including live video

  No violence, sexual content, gambling or drugs in the app itself. The expected rating is around Teen / 16+.
- **News app:** No.
- **Government app:** No.
- **Financial features:** None. Coins are in-app currency; creators can redeem only coins earned from other users as a mobile recharge (no bank or cash transfers).
- **Health:** No.

### Data safety

**General:**
- Data is encrypted in transit: **Yes**.
- Users can request deletion: **Yes**, in the app and at https://goreto.org/delete-account.
- Data shared with third parties: **No** (service providers that process data for us, such as hosting, push notifications and calls, do not count as sharing).

**Collected** (all for *App functionality*, plus *Analytics* where noted; none for advertising):

| Data type | Collected | Optional | Why |
|---|---|---|---|
| Name | Yes | No | Profile |
| Email address | Yes | No | Account, sign-in codes |
| User IDs | Yes | No | Account |
| Approximate location | Yes | Yes | Nearby people, distance |
| Precise location | Yes | Yes | Nearby people |
| Photos and videos | Yes | Yes | Posts, profile photo |
| Voice or sound recordings | Yes | Yes | Voice messages, videos |
| Messages (in-app) | Yes | Yes | Chat |
| Other user-generated content | Yes | Yes | Comments, captions |
| Purchase history | Yes | Yes | Coins |
| App interactions | Yes | No | Feed ranking, Creator Insights (App functionality, Analytics) |
| Device or other IDs | Yes | No | Push notifications, active sessions |
| Crash logs / diagnostics | No | | |
| Contacts, calendar, SMS, health, financial info | No | | |

### Permission declarations Play may ask for
- **Full-screen intent (`USE_FULL_SCREEN_INTENT`):** core use is *Calling*. Incoming audio/video calls from other users ring on the lock screen.
- **Foreground service type `phoneCall`:** keeps an incoming or ongoing call alive while the screen is off.
  - Demo video: call the reviewer account from a second phone and show the ringing screen.
- **Background location:** not used (removed in 1.1.0).
- **Advertising ID:** not used (removed in 1.1.0).

### Release steps
1. Create the app → upload `app-release.aab` to **Internal testing** → add your own email as tester → check that it installs.
2. **New personal developer account only:** run a **Closed test** with at least 12 testers for 14 days before you can apply for Production.
3. Production → roll out.

---

## App Store Connect answers

### App Privacy
- **Tracking:** **No**, the app does not track users. There is no App Tracking Transparency prompt and no ads.
- **Data linked to the user** (purpose: App Functionality; Product Interaction also Analytics):
  - **Contact Info:** Name, Email Address
  - **User Content:** Photos or Videos, Audio Data, Other User Content, Emails or Text Messages (in-app chat)
  - **Location:** Precise Location, Coarse Location
  - **Identifiers:** User ID, Device ID
  - **Purchases:** Purchase History
  - **Usage Data:** Product Interaction
- This matches `ios/Runner/PrivacyInfo.xcprivacy`.

### Age rating
Answer:
- Unrestricted web access: No
- User-generated content: Yes
- Messaging and chat: Yes
- Live streaming: Yes
- Location sharing: Yes (approximate distance)
- Mature or suggestive themes: None in the app itself

The expected result is **17+** (because of open UGC, chat and live with strangers).

### App Review notes (paste, then add the login)

```
Thank you for reviewing Goreto Nepali Dating App. The app is for adults
(18+); date of birth is checked at sign-up.

Sign in: tap "Log in", enter the email and password below. You can also
tap "Continue as Guest" to browse without an account.

Main areas:
- Home: For You feed of videos and photos. Long-press a post for
  Report / Not Interested.
- Reels: full-screen short videos. Long-press for Report / Not Interested.
- Live: live streams; viewers can send gifts.
- Nearby / Match: people near you. Location is used only while the app
  is open ("While Using"). Distance is approximate.
- Chat: messages, voice notes, audio and video calls.
- Profile: the chart icon at the top opens Creator Insights.

Safety (Guideline 1.2):
- Report: posts and reels (long-press), comments (three-dot menu on the
  comment), and users (three-dot menu on a profile or at the top of a chat).
- Block: any user, from the same three-dot menu on a profile or in a chat.
- Users agree to the Terms (EULA) at sign-up: https://goreto.org/terms
- Our team reviews reports within 24 hours and removes content and
  bans users who break the rules.

Payments: coins are sold only through Apple In-App Purchase
(Wallet > Deposit). Coins are used for gifts, paid chat time and
subscriber content. Purchased coins never expire and cannot be cashed out.

Creator earnings (Wallet > Redeem): creators can redeem only the coins
they EARNED from other users (gifts received, paid chat, subscriptions)
as a mobile recharge in Nepal (NTC / Ncell). Coins bought with In-App
Purchase or received as bonuses (referral, daily streak) cannot be
redeemed; the server enforces this. 10 coins = NPR 1. Requests are
reviewed by our team, and rejected requests return the coins.

Account deletion: Settings > Delete Account (also
https://goreto.org/delete-account).

Demo account:
Email:    review@goreto.org
Password: (see below)
```

### Submit steps
1. Wait for the Codemagic build of tag `v1.1.0` to reach **TestFlight** (version 1.1.0).
2. Create version 1.1.0 and fill in the listing, the screenshots, App Privacy and the age rating.
3. Create the 4 coin IAPs and attach them to the version.
4. Choose the TestFlight build, add the review notes and the login, then **Submit for Review**.
