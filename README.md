# Photo Cleanup

[한국어](README.ko.md)

A free Mac app that finds duplicate, similar, blurry, dark and unclear photos in your Photos library. You choose what goes. The app never deletes anything by itself.

![Similar photos grouped, with a suggestion for which one to keep](docs/similar.png)

- **Your photos stay private.** They are examined on your Mac, and the app never uploads them.
- **Quick to go through.** Arrow keys move, Space marks a photo and Return shows it larger. You can also mark a whole category at once.
- **You decide.** Nothing is marked in advance. You review your choices, macOS asks once more, and deleted photos wait in Recently Deleted for about 30 days. Favourites cannot be marked.
- **Make your own criteria (optional).** Describe what you want, such as "food photos over 2 years old", and an AI turns it into a new category.

The app is in English and Korean and follows your Mac's language.

## Install

You need macOS 15 or later. It is built for Apple silicon and Intel Macs, but has only been run on Apple silicon so far.

### With one line in Terminal

```
curl -fsSL https://raw.githubusercontent.com/Ohhdol/photo-cleanup/main/install.sh | bash
```

This downloads the newest release, checks that the file is not damaged, puts the app in Applications and opens it. Run the same line again to update. Then press **Start** and allow full access to your photos.

**Good to know:** macOS usually does not show its "cannot check the developer" warning for apps installed this way. Apple has still not checked this app. You can read [the script](install.sh) before you run it.

### Without Terminal

1. Download `Photo-Cleanup.zip` from [Releases](../../releases), open it, and move **Photo Cleanup** to Applications.
2. Open the app. macOS will warn that it cannot check the developer. Press **Done**, not Move to Trash.
3. Go to **System Settings > Privacy & Security**, scroll down, and press **Open Anyway**. You only do this once per version.
4. Press **Start** and allow full access to your photos.

**Why the warning?** Apple shows it for every app whose maker has not joined its paid developer programme, and this project has not. It means Apple has not checked the app. If you prefer, read the code and [build it yourself](#build-it-yourself).

To check that your download is complete and unchanged, run this in Terminal and compare the result with the one on the release page:

```
shasum -a 256 ~/Downloads/Photo-Cleanup.zip
```

## Before you start

- With iCloud Photos, deleting a photo also deletes it on your iPhone and iPad.
- On a new Mac, wait until the Photos app has finished loading your library.
- Delete about five photos first, then bring them back from Recently Deleted, so you know how it works.
- The first scan of a large library can take an hour or more. You can close the app and continue later.

## Making your own criteria with an AI

Everything else works without this. Press **Add Criterion** and choose one:

| Connect with | What you need | Cost |
|---|---|---|
| ChatGPT account | A paid ChatGPT plan | Uses some of your plan's allowance |
| OpenAI API key | [An OpenAI API account](https://platform.openai.com/api-keys) | Per use, billed by OpenAI |
| Claude API key | [A Claude Console account](https://platform.claude.com/settings/keys) | Per use, billed by Anthropic |

**Claude Pro and Max plans do not work here.** Anthropic [does not allow](https://code.claude.com/docs/en/legal-and-compliance) other apps to use them, so an API key is the only way.

With an API key, the app starts with the company's top model. You can pick a cheaper one from the **⋯** menu. Setting a spending limit at OpenAI or Anthropic is a good idea.

![Describing a criterion in the chat and checking sample photos](docs/chat.png)

The AI receives what you type and the wording of your criteria. It does not receive photos, file names, places, album names or how many photos match. [SECURITY.md](SECURITY.md) explains how your sign-in and keys are protected.

## Build it yourself

You need Apple's Command Line Tools (`xcode-select --install`). Xcode is not needed, and there are no other dependencies.

```
./test.sh     # run the tests
./build.sh    # make dist/Photo-Cleanup.zip
```

To try the app with made-up pictures instead of your own library:

```
swift demo.swift demo
swift run CleanApp --demo "$PWD/demo"
```

| Folder | What it does |
|---|---|
| `Sources/PhotoCore` | Measures photos, groups them and applies criteria |
| `Sources/AILink` | Sign-in, keys and everything that goes online |
| `Sources/CleanApp` | The app's screens |

## Licence

[MIT](LICENSE). This project is not connected with Apple, OpenAI or Anthropic.
