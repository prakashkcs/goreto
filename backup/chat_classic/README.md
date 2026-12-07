# Chat screens: classic design (backup)

These are the chat list (Chats tab) and the 1:1 chat screen as they were
before the December 2026 chat redesign:

- `chat_list_screen.dart.txt`: "Messages" title, a separate search mode,
  plain Direct/Groups tabs, one bordered card per conversation.
- `chat_screen.dart.txt`: circle buttons with coloured borders in the app
  bar, pink-blue-cyan bubbles, square attach and send buttons.

- `group_chat_screen.dart.txt` and `group_chat_list_tab.dart.txt`: the
  group chat screen and the Groups tab (grey bubbles, plain bar, flat
  rows). `group_ui.dart.txt` is the shared group style file; it did not
  change, the copy is only there so the set is complete.

To go back to them:

    cp backup/chat_classic/chat_list_screen.dart.txt lib/screens/chat/chat_list_screen.dart
    cp backup/chat_classic/chat_screen.dart.txt lib/screens/chat/chat_screen.dart
    cp backup/chat_classic/group_chat_screen.dart.txt lib/screens/chat/group_chat_screen.dart
    cp backup/chat_classic/group_chat_list_tab.dart.txt lib/screens/chat/group_chat_list_tab.dart

Only the look changed. Sending, requests, calls, pins, reactions, voice
messages and chat packages work the same in both versions.
