<p align="center"><img src="logo/final/icon-1024.png" alt="" width="128"></p>
<h1 align="center">Litewren</h1>
<p align="center">
  <b>The tiny browser for Mac.</b><br>
  Calm, native and open source, in a 1.4 MB download.
</p>
<p align="center">
  <a href="../../releases/latest"><b>Download for Mac</b></a> &nbsp;·&nbsp;
  <a href="#install">Install</a> &nbsp;·&nbsp;
  <a href="#keyboard-shortcuts">Shortcuts</a> &nbsp;·&nbsp;
  <a href="#questions">Questions</a> &nbsp;·&nbsp;
  <a href="../../issues">Report a problem</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/browse-dark.png">
  <img src="docs/browse-light.png" alt="Litewren showing an article, with pinned sites, a tab group and recent tabs in the sidebar">
</picture>

> [!NOTE]
> Litewren is an **early alpha**. It's fun to use and still has rough edges, so keep another browser for banking and other important accounts.

## What you can do

### Turn distractions to dust

Press **⇧⌘H**, click anything you don't want to see, and it dissolves. Litewren remembers it the next time you visit, and one click brings everything back.

<img src="docs/hide-items.png" alt="A newsletter banner breaking into coloured dust while the article stays in place">

### See pages side by side

Drag a tab onto the page to split the view. You can have up to four pages open together.

<img src="docs/split-view.png" alt="Two web pages open next to each other in split view">

### Keep tabs tidy

Pin the sites you use every day, collect tabs in coloured folders, and drag to rearrange them. Tabs you haven't used for a while go to sleep to save memory, and wake when you return.

<img src="docs/new-tab.png" alt="A new tab with a search box, favourites and recently visited sites">

### Find your way back

Your history is grouped by day and easy to search. You can remove one visit, the last hour, or everything.

<img src="docs/history.png" alt="The history panel listing today's visits with a search box">

### Browse privately

Private windows forget their history, cookies and tabs when you close them.

<img src="docs/private.png" alt="A dark private window with a search box">

**Also included:** blocking for many common ads, trackers and cookie notices, find on page, light and dark modes, tabs along the top if you prefer them, and support for Reduce Motion.

## Install

**You need** macOS 14 Sonoma or later. Litewren is tested on Apple silicon. The Intel version is included but hasn't been tested yet.

1. [Download the latest `.dmg`](../../releases/latest) and open it.
2. Drag **Litewren** to **Applications**.
3. Open Litewren. macOS will block it the first time, because this release isn't notarized by Apple.
4. If you trust the download, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. You only need to do this once for each version.

<details>
<summary><b>Check that your download is genuine</b></summary>

Download the `.sha256` file from the same release into the same folder, then run this in Terminal:

```sh
cd ~/Downloads && shasum -a 256 -c Litewren-*.dmg.sha256
```

It should end with `OK`.
</details>

<details>
<summary><b>Update or uninstall</b></summary>

**Update:** quit Litewren, download the new version, and replace the app in Applications. Your tabs and settings stay.

**Uninstall:** quit Litewren and move it to the Bin. To remove your data too, press **⇧⌘G** in Finder and delete each of these:

- `~/Library/Application Support/Litewren`
- `~/Library/Caches/app.litewren.browser`
- `~/Library/HTTPStorages/app.litewren.browser`
- `~/Library/WebKit/app.litewren.browser`
</details>

## Keyboard shortcuts

| Do this | Press |
|---|---|
| Open a new tab | ⌘T |
| Search or edit the address | ⌘L |
| Hide distracting items | ⇧⌘H |
| Open a private window | ⇧⌘N |
| Reopen a closed tab | ⇧⌘T |
| Add a page to split view | ⌃⇧= |
| Group the selected tabs | ⌃⌘N |
| Switch between recent tabs | ⌃Tab |
| Search your tabs | ⇧⌘A |
| Find on the page | ⌘F |
| Hide the sidebar | ⌘\ |
| Hide everything but the page | ⌘S |
| Show history | ⌘Y |
| Show downloads | ⇧⌘J |

## Your privacy

- **No account, analytics or tracking.** The Litewren project receives nothing from the app.
- **Your data stays on your Mac.** That includes tabs, history, hidden items and settings.
- **Who it contacts:** the websites you open, including for their icons, and the search engine you choose. Google is the default, and you can change it with **⌘,**.

## Questions

<details>
<summary><b>How can it be so small?</b></summary>

Litewren uses WebKit, the web engine already built into macOS, so it doesn't need to bring its own. WebKit is updated along with macOS, so keep your Mac up to date.
</details>

<details>
<summary><b>Will it block every ad?</b></summary>

No. The built-in list covers about 100 ad and tracker networks, so some ads get through, especially on YouTube. If blocking breaks a site, you can pause it there from the **•••** menu.
</details>

<details>
<summary><b>Can it use my saved passwords or extensions?</b></summary>

Not yet. Litewren has no password manager, passkey or extension support of its own. You can copy a login from Apple's Passwords app.
</details>

<details>
<summary><b>An item I hid has come back. Why?</b></summary>

The site has probably changed its layout. Hide it again and Litewren will remember the new one.
</details>

<details>
<summary><b>Does it run on iPhone or Windows?</b></summary>

No, it's only for Mac.
</details>

## Not there yet

- Password filling, passkeys and extensions
- Bookmark import and syncing between devices
- Full ad blocking lists
- Automatic updates
- Sites that ask for a password in a system pop-up

## Get involved

- **Found a bug?** [Open an issue](../../issues) with your macOS version and what happened.
- **Found a security problem?** Please report it privately. See [SECURITY.md](SECURITY.md).
- **Want to help build it?** Start with [CONTRIBUTING.md](CONTRIBUTING.md).

<details>
<summary><b>Build it yourself</b></summary>

You only need Apple's free command line tools, not the full Xcode app.

```sh
xcode-select --install     # once
./build.sh                 # builds build/Litewren.app
open build/Litewren.app
./test.sh                  # runs the tests
./release.sh               # builds the .dmg in dist/
```
</details>

## Licence

Litewren is free to use, change and share under the [MIT licence](LICENSE).

It is an independent project and is not affiliated with Apple. The websites in the screenshots are made-up examples.
# litewren
# litewren
