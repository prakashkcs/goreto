# Settings screen: classic design (backup)

`settings_screen.dart.txt` is the Settings screen as it was before the
categorised redesign (December 2026): one neon-bordered card per section
(Account, Subscription & Monetization, KYC, Camera & Video, Sounds &
Vibration, Wallet, App) with a tinted tile per row.

To go back to it:

    cp backup/settings_classic/settings_screen.dart.txt lib/screens/settings/settings_screen.dart

The redesign also added a "Hide navigation bar" switch (General section),
backed by `lib/services/system_ui_prefs.dart` and MainActivity. The classic
file does not show that switch; the bar keeps its last saved setting.
