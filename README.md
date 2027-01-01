<p align="center">
  <img src="docs/cover.png" alt="bb for iPhone: a native client for bb, the IDE for coding agents">
</p>

[bb](https://github.com/get-bb/bb) runs coding agents on your computer or server. This app puts them on your iPhone: read what they are doing, answer their questions and start new threads. Written in SwiftUI.

It is an unofficial client, not made or endorsed by the bb team. The app's interface is in Russian for now.

<p align="center">
  <img src="docs/home.png" width="32%" alt="Home screen: projects, agents waiting for an answer and today's meetings">
  <img src="docs/chat.png" width="32%" alt="Chat: an agent's reply with its steps collapsed">
  <img src="docs/decisions.png" width="32%" alt="Decisions: a question from an agent with three options">
</p>
<p align="center">
  <img src="docs/approval.png" width="32%" alt="A command waiting for approval, in the dark theme">
  <img src="docs/list.png" width="32%" alt="Thread list with usage limits">
  <img src="docs/today.png" width="32%" alt="Today: the plan for the day">
</p>

It also has Home Screen and Lock Screen widgets, voice dictation, photo and file attachments, a Share menu item that puts links, text, photos and files into a new thread, and notifications you can reply to without opening the app.

Hold the Send button to choose the agent, model, effort and access for a message.

## Get started

You need Xcode 27.1, an iPhone with iOS 26 or later, and bb with remote access through [getbb.app](https://getbb.app). Tested with bb 0.52; other Xcode versions have not been tried.

1. Clone the repository and create your signing settings:

   ```bash
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```

2. Put your Team ID and a bundle ID of your own into `Config/Local.xcconfig`. Git ignores this file.
3. Open `BBApp.xcodeproj` and run the `BBApp` scheme on your iPhone.
4. In bb on your computer, open Settings → Mobile and add a phone. Scan the QR code with the app.

<details>
<summary>Your Apple account does not support push notifications?</summary>
<br>

Remove `aps-environment` and `com.apple.developer.usernotifications.communication` from `Config/BBApp.entitlements`. Everything except notifications keeps working.

</details>

### Try it without bb

The repository includes a fake server with made-up data:

```bash
node BBAppTests/Tools/mock-gateway.mjs
```

Run the app in the simulator, then enter the address `http://demo.localhost:42998` and the code `ABCD-EFGH`.

## Plugins

The chat works with bb alone. Some screens read data from bb plugins, and if one is missing, its screen tells you so.

| Feature | Plugin | Where to get it |
|---|---|---|
| Tasks | `tasks` | Built into bb |
| Notifications | `push-notifications` | Built into bb, also needs the [push relay](Server/push-relay/README.md) and your own APNs key |
| Decisions | `ask-owner` | [sstark21/bb-plugins](https://github.com/sstark21/bb-plugins) |
| Cards in answers | `genui` | [ComicBit/bb-plugin-genui](https://github.com/ComicBit/bb-plugin-genui) |
| Suggested replies | `composer-predictions` | [MacHatter1/bb-plugin-composer-predictions](https://github.com/MacHatter1/bb-plugin-composer-predictions) |
| Today, widgets, project folders, usage limits | `today`, `widgets`, `project-folders`, `usage-pace` | Not published yet |

## Development

| Folder | Contents |
|---|---|
| `BBApp` | The app: `Core` for data and networking, `Features` for screens |
| `BBWidgets`, `Widgets` | Widgets and the code they share with the app |
| `BBNotifications` | Notification extension: reply buttons and project icons |
| `BBShare` | Share extension: hands links, text and files over to the app through an App Group |
| `Shared` | Design tokens and Markdown rendering |
| `Web` | Source of the card page. After changes, run `npm ci && npm run build` there and commit the result in `BBApp/Resources/Cards` |
| `Server/push-relay` | Sends bb notifications through APNs |

Run the unit tests with the `BBApp` scheme. The `BBAppUITests` scheme needs the fake server: each test file names its port and arguments, and tests without a server are skipped. The push relay has its own tests: `node --test` in `Server/push-relay`.

Code comments are in Russian.

## License

[MIT](LICENSE). Third-party code and icons are listed in [THIRD_PARTY.md](THIRD_PARTY.md).
