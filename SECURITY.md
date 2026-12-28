# Security and privacy

## Who can see what

| | The maker of this app | OpenAI or Anthropic | Stays on your Mac |
|---|---|---|---|
| Your photos | No | No | Yes |
| Your ChatGPT password | No | You type it on OpenAI's own page | Never reaches the app |
| Your sign-in or API key | No | Only the company it belongs to | Yes, in the Keychain |
| Your chat and criteria | No | Only the company you chose | Your criteria are saved, the chat is not |

The project has no server, no analytics, no crash reports and no automatic updates, so nothing is ever sent to the maker.

## How sign-ins and keys are protected

- They are kept in the macOS Keychain, not in a plain file, and are not marked for iCloud syncing.
- The app can contact only `auth.openai.com`, `api.openai.com` and `api.anthropic.com`, over HTTPS. It does not follow redirects. All of this is in [`Net.swift`](Sources/AILink/Net.swift).
- A key pasted under the wrong company is stopped before it is sent.
- A key is saved only after its company accepts it, and the app never shows it again. Keys are not written to logs or error messages.
- Changing company starts a new conversation, so your words to one are not passed to the other.
- ChatGPT sign-in uses OAuth with PKCE and a one-time state value. The answer comes back to an address on your own Mac, and OpenAI's signature is checked. The sign-in also asks for your name and email address. The app does not show or use them, and they stay in the Keychain with the sign-in.
- The AI can only suggest a criterion. It cannot mark or delete photos.
- The app is built with Apple's hardened runtime, which makes it harder for other programs to load code into it or read its memory.

## What this cannot protect against

- Harmful software already running on your Mac under your account.
- Changed copies of the app. Get it only from this repository, with the install line in the README or from the Releases page. The install line compares the checksum for you. That catches a damaged download, but not a break-in to this GitHub account, because the checksum is kept in the same place.
- What OpenAI or Anthropic do with the text you send. Their own terms apply.

The app is not notarized by Apple. After an update, macOS may ask whether the new version may use your saved key. Allow it only if you installed the update yourself, or press Deny and connect again.

## If a key may have leaked

Delete it on the [OpenAI](https://platform.openai.com/api-keys) or [Anthropic](https://platform.claude.com/settings/keys) key page straight away. That makes every copy useless. For ChatGPT, use **Sign out of ChatGPT** in the app's **⋯** menu.

## Reporting a problem

Please use **Report a vulnerability** on this repository's Security tab, not a public issue. Never include a real key.
