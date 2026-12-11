<div align="center">

<img src="docs/images/icon.png" width="128" alt="AudioApp icon: an open book below a sound wave">

# AudioApp

**AudioApp is a Mac app that changes a text PDF into an audiobook.**

![macOS 26 or later](https://img.shields.io/badge/macOS-26%2B-A9744A)
![Swift 6.2 or later](https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white)
[![MIT license](https://img.shields.io/badge/license-MIT-3B2F25)](LICENSE)

[Functions](#functions) · [Install](#install) · [Limits](#limits) · [Privacy](#privacy) · [Development](#development)

<img src="docs/images/book-overview.webp" width="900" alt="The Overview tab of a book with its cover, its details and the Look up online button.">

</div>

The app finds the chapters of the book and makes one audio file for each chapter.
Natural [Kokoro](#kokoro-voices) voices read the text on your Mac. You can also use the Apple voices.
A player in the app plays the files and keeps your position in each book.

## Functions

| Function | What it does |
| --- | --- |
| [Import a PDF](#import-a-pdf) | Adds a book to the library |
| [Library](#library) | Shows all your books |
| [Chapters](#chapters) | Finds the chapters and lets you select them |
| [Create the audiobook](#create-the-audiobook) | Makes one M4A file for each chapter |
| [Voice and speed](#voice-and-speed) | Sets the voice that reads the book |
| [Kokoro voices](#kokoro-voices) | Reads the book with a natural voice |
| [Advanced Audio](#advanced-audio) | Adjusts the text, the pauses and the sound |
| [Player](#player) | Plays the audiobook and keeps your position |
| [Menu bar and media keys](#menu-bar-and-media-keys) | Controls the player from other apps |

The book in these pictures is *Meditations* by Marcus Aurelius. George Long translated it, and it is in the public domain.
The PDF is from [Global Grey](https://www.globalgreyebooks.com/meditations-aurelius-ebook.html). It is not part of the app.

### Import a PDF

<img src="docs/images/import.webp" width="900" alt="The empty Library page with the text No books yet and the Import PDF button.">

When you start the app for the first time, it asks for an output folder.
The app puts the audio files in this folder.

1. Click **Choose Folder…**.
2. Select a folder.
3. Click **Choose**.

Then import a book:

1. Click **Import PDF**, or press <kbd>⌘</kbd><kbd>O</kbd>.
2. Select one or more PDF files.
3. Click **Import**.

You can also drag PDF files onto the window.

The app makes a copy of the PDF and does not change your file.
It finds the title and the author, and it uses one of the first pages as the cover.
If the same file is already in the library, the app tells you.

### Library

<img src="docs/images/library.webp" width="900" alt="The Library page with one book. The book shows its cover, title, author and number of pages.">

The **Library** page shows your books. The newest book is first.

- To open a book, click it.
- To find a book, type its title or author in the **Search title or author** box.

To remove a book:

1. Control-click the book.
2. Select **Remove from Library…**.
3. Click **Remove**.

The app deletes only its copy of the PDF and its data for the book.
Your PDF file and the finished audio files stay on your Mac.

Each book has three tabs:

| Tab | Contents |
| --- | --- |
| **Overview** | The cover, the title, the author and other details |
| **Chapters** | The list of chapters and the **Create Audiobook** button |
| **Pages** | The text that the app found on each page |

If the app did not find the title or the author in the PDF, click **Look up online**.
The app then looks for the book in [Open Library](https://openlibrary.org).
It does not replace a title or an author that came from the PDF.

### Chapters

<img src="docs/images/chapters.webp" width="900" alt="The Chapters tab with 19 chapters. The Include column has a check mark for 15 chapters, but not for the title page, the colophon and the contents.">

The app finds the chapters automatically. It tries these methods in this sequence:

1. **Bookmarks**: the app uses the bookmarks in the PDF.
2. **Table of contents**: the app reads the printed contents pages and finds each title in the text.
3. **Fixed chunks**: the app divides the book into parts of 20 pages.

If the table of contents gives two times as many chapters or more, the app uses the table of contents.

The **Include** column shows the chapters that will become audio.
At first, the app does not include parts such as the cover, the copyright page, the notes and the index.

1. Open a book.
2. Click **Chapters**.
3. Examine the list.
4. Select the **Include** checkbox of each chapter that you want to hear.
5. Clear the checkbox of each other chapter.

To see the first page of a chapter, double-click its row.
If the **Match** column shows **Estimated**, the start of the chapter is possibly not correct.

### Create the audiobook

<img src="docs/images/create-audiobook.webp" width="900" alt="The Chapters tab while the app makes an audiobook. Seven chapters are ready, one is at 75 percent and the others are in the queue.">

1. Open the **Chapters** tab of the book.
2. Click **Create Audiobook**.

The app makes the chapters in the sequence of the book.
The **Audio** column shows the status of each chapter.
You can listen to a chapter when its file is ready.

- To stop the work, click **Stop**. The finished chapters stay.
- To continue, click **Create Audiobook** again.
- To make one chapter first, Control-click it. Then select **Render Next**.

If you quit the app before the audiobook is complete, the app continues when you open it again.
It does not make the finished parts again.

The app removes page headers, page numbers and footnotes before the voice reads the text.

The files go into your output folder. Each book has its own folder:

```text
Audiobooks/
└── Meditations/
    ├── 01 - Preface.m4a
    ├── 02 - Biographical Sketch Of Marcus Aurelius Antoninus.m4a
    ├── 03 - The Philosophy Of Marcus Aurelius Antoninus.m4a
    ├── 04 - Book I.m4a
    └── …
```

Each file contains the chapter title, the book title, the author, the chapter number and the cover.

To use a different output folder:

1. Click **Storage & Settings**.
2. Click **Change…**.
3. Select a folder.
4. Click **Choose**.

### Voice and speed

<img src="docs/images/voice.webp" width="790" alt="The Voice card with the voice menu, the Speed slider and the Reset button.">

1. Click **Storage & Settings**.
2. Select a voice from the **Voice** menu.
3. Move the **Speed** slider to make the voice slower or faster.

The menu has two groups of voices:

| | Natural voices (Kokoro) | Apple voices |
| --- | --- | --- |
| **Voices** | 15 English voices, American and British. The default is **Heart**. | The English voices on your Mac |
| **Speech engine** | The [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) model | The speech function of macOS |
| **Before the first use** | One download of about 1 GB | No download is necessary |
| **Speed** | Yes | Yes |
| **Pitch** | No | Yes |

A new voice or speed applies only to audiobooks that you create after the change.

### Kokoro voices

Kokoro-82M is an open text-to-speech model with 82 million parameters. The app uses it for the natural voices.

- **Model**: the app uses the [Core ML version](https://huggingface.co/FluidInference/kokoro-82m-coreml) of the model. The [FluidAudio](https://github.com/FluidInference/FluidAudio) package operates it.
- **Download**: the app downloads the model from Hugging Face when it uses a Kokoro voice for the first time. You can also click **Download** on the **Voice** card.
- **Delete**: to get the disk space back, click **Delete** on the **Voice** card.
- **Voices**: the app has the English voices with grade C or higher on the [Kokoro voice list](https://huggingface.co/hexgrad/Kokoro-82M/blob/main/VOICES.md).
- **Sentences**: Kokoro reads one sentence at a time. Thus the app knows the exact start of each sentence.

### Advanced Audio

<img src="docs/images/advanced-audio.webp" width="900" alt="The Advanced Audio tab with the Preview, Reading and Pauses cards.">

The app has recommended values for the text, the pauses and the sound. To change them:

1. Click **Storage & Settings**.
2. Click **Advanced Audio**.
3. Change a value.
4. Click **Play With These Settings** to hear a sample.
5. Click **Play Original** to hear the sample without the changes.

| Card | What you can change |
| --- | --- |
| **Reading** | How the voice reads abbreviations, Roman numerals and dashes, and the pitch of the voice (Apple voices only) |
| **Pauses** | The silence after headings, between paragraphs, and at the start and end of a chapter |
| **Sound** | The loudness, the sample rate and the bit rate |

To get the recommended values again, click **Reset to Recommended**.
To hear the changes in a finished audiobook, click **Create Audiobook** again for that book.

### Player

<img src="docs/images/player.webp" width="380" alt="The Player window with the cover, the play controls, the speed menu, the sleep timer and the list of chapters.">

1. Open a book.
2. Click **Play**.

If the chapter has no audio file, the app makes the file first. Then the player starts automatically.

| Control | Result | Key |
| --- | --- | --- |
| Play or pause | Starts or stops the sound | <kbd>Space</kbd> |
| Back | Goes back 15 seconds | <kbd>←</kbd> |
| Forward | Goes forward 30 seconds | <kbd>→</kbd> |
| Previous chapter | Goes to the start of the chapter or to the previous chapter | <kbd>⌘</kbd><kbd>←</kbd> |
| Next chapter | Goes to the next chapter | <kbd>⌘</kbd><kbd>→</kbd> |

- **Speed menu**: select a speed from 1× to 2.5×. The app keeps a speed for each book.
- **Sleep menu**: select **End of chapter**, **15 minutes**, **30 minutes** or **60 minutes**. The timer counts only while the player plays.
- **Saved position**: the app saves the sentence that you hear. Thus your position stays correct if you change the voice and create the audiobook again.

### Menu bar and media keys

<img src="docs/images/menu-bar.webp" width="300" alt="The menu bar window with the book, the chapter, the play controls and the speed menu.">

Click the AudioApp icon in the menu bar to control the player.
You can play, pause, go back, go forward and change the speed.
You can also open the player window or the library window.

The media keys on your keyboard and the controls in Control Center also operate the player.

## Install

You must have a Mac with Apple silicon and macOS 26 or later.
For the Kokoro voices, you must also have about 1 GB of free disk space and an internet connection for the download.

### Download the app

The [Releases](https://github.com/GeorgeDanicico/audioapp/releases) page shows all the versions and their changes.
If the page has no version, build the app from the source code.

1. Open the [Releases](https://github.com/GeorgeDanicico/audioapp/releases) page.
2. Download the `.dmg` file of the latest version.
3. Open the `.dmg` file.
4. Drag **AudioApp** onto the **Applications** folder in the window.
5. Open the app from your **Applications** folder. macOS blocks the first start, because Apple did not notarize the app.
6. Open **System Settings** and click **Privacy & Security**.
7. Find the message about AudioApp and click **Open Anyway**.

### Build the app

You must have Swift 6.2 or later.
The Command Line Tools are sufficient. Xcode is optional.

1. If the Command Line Tools are not on your Mac, install them:

   ```sh
   xcode-select --install
   ```

2. Get the source code:

   ```sh
   git clone https://github.com/GeorgeDanicico/audioapp.git
   cd audioapp
   ```

3. Build and open the app:

   ```sh
   scripts/run.sh
   ```

4. To keep the app, move `build/AudioApp.app` to your **Applications** folder.

## Limits

- The PDF must contain text. The app cannot read scanned pages.
- The app cannot open a PDF that needs a password.
- The app has only English voices.
- The app is for books with usual paragraphs. It has no special function for tables, formulas or pages with columns.
- You cannot change the name of a chapter. You cannot join or divide chapters.
- The app does not keep your **Include** changes after you quit. Make the audiobook before you quit.
- The app does not make one file for the full book.

## Privacy

- The app does all the work on your Mac. It does not send your PDF files or your audio files to a server.
- The app uses the network only to download the Kokoro model and when you click **Look up online**.
- The model download comes from [Hugging Face](https://huggingface.co/FluidInference/kokoro-82m-coreml). The app does not send the text of your books.
- **Look up online** sends the ISBN of the book to [Open Library](https://openlibrary.org). It can also send the title and the author.
- The app operates in the macOS sandbox. It can use only its private folder and the files and folders that you select.

## Development

### Commands

```sh
scripts/build-app.sh          # Build build/AudioApp.app
scripts/build-app.sh --debug  # Build the debug version
scripts/run.sh                # Build and open the app
scripts/test.sh               # Run all the tests
scripts/make-icons.sh         # Make Resources/AppIcon.icns again
```

Use `scripts/test.sh` to run the tests. It adds the options that `swift test` must have without Xcode.
You can also open `Package.swift` in Xcode.

### Project layout

| Path | Contents |
| --- | --- |
| `Sources/AudiobookCore/` | The core library: PDF import, chapters, text, speech, audio files and library data |
| `Sources/AudioApp/` | The SwiftUI app: windows, player and menu bar |
| `Tests/AudiobookCoreTests/` | The tests of the core library |
| `Resources/` | The app icon, `Info.plist` and the sandbox permissions |
| `scripts/` | The scripts that build, run and test the app |
| `docs/` | The design document and the plans |
| `Spikes/` | Small experiments that the app does not use |

- [CLAUDE.md](CLAUDE.md) tells you where to make a change and which rules to obey.
- [docs/DESIGN.md](docs/DESIGN.md) gives the reasons for the design. Some functions in it are not in the app.

The app saves its data as JSON files, not with SwiftData.
SwiftData needs a macro plugin that is not in the Command Line Tools.

## License

AudioApp has the [MIT license](LICENSE).
The Kokoro-82M model and its Core ML version have the Apache 2.0 license.

The FluidAudio package also contains a LuxTTS word list that was made with eSpeak NG (GPL-3.0).
Kokoro does not use this list, but the build puts it in the app. Read its license before you distribute a build.
