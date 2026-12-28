# Pear.

**Your whole watch life in one native iOS app.**

> **Also on desktop and Android.** Pear. has companion apps for desktop and Android, built in Kotlin with the same design language: Liquid Glass styling and the same focus on smooth, light performance. Find them in the [Kotlin repository](https://github.com/azeezfedille/Pear-Kotlin).

Pear. brings your library, your watch history, your Stremio add-ons, your Jellyfin and Plex servers and an optional peer-to-peer engine into a single app. It plays everything in a hardware-accelerated native player, wrapped in an iOS 26 Liquid Glass interface that goes easy on your battery.

It's pure SwiftUI: no web views, no cross-platform shell. It runs on iPhone and iPad, and each profile gets its own history, library and content rules. It can also keep your devices in step with **Pear.pair** and play the same title together with friends in a **watch party**.

> Pear. doesn't host, provide or index any media. Sources come only from the add-ons, servers and links you add yourself. Everything is saved per profile and stays on your device unless you connect a service or sign in to Pear.pair.

## A note on AI assistance
The app was created with the assistance of AI tools. They helped throughout the development. However the ideas and directions and decisions behind the app were human made, and the app went through multiple tests to confirm that it is up to standards. 


## Screenshots

<p align="center">
  <img src="docs/screenshots/01.webp" width="23%" alt="Home with the trending hero carousel">
  <img src="docs/screenshots/02.webp" width="23%" alt="Home rows: Continue Watching and recommendations">
  <img src="docs/screenshots/03.webp" width="23%" alt="Explore with genre, year and sort filters">
  <img src="docs/screenshots/04.webp" width="23%" alt="Library with Watching, Completed and Plan to Watch">
</p>
<p align="center">
  <img src="docs/screenshots/05.webp" width="23%" alt="Title page with ratings and play button">
  <img src="docs/screenshots/06.webp" width="23%" alt="Seasons, episode cards and trailers">
  <img src="docs/screenshots/09.webp" width="23%" alt="Profile switcher with Simkl and Downloads">
  <img src="docs/screenshots/10.webp" width="23%" alt="Profile page with integrations and library settings">
</p>
<p align="center">
  <img src="docs/screenshots/07.webp" width="46%" alt="Player controls in landscape">
  <img src="docs/screenshots/08.webp" width="46%" alt="Player info card in landscape">
</p>

## At a glance

| | |
|---|---|
| **Native iOS** | Swift and SwiftUI built for iOS 26, on iPhone and iPad |
| **Native player on AetherEngine** | FFmpeg demuxing with VideoToolbox hardware decoding. MKV and nearly every audio codec at native-player battery cost |
| **Liquid Glass interface** | System glass on the profile button, navigation and player controls, with a full-bleed hero and collapsing title pages |
| **iPad layout** | A glass sidebar, a poster-panel Home that folds away as you scroll, and a full-window source picker |
| **Battery-aware and smooth** | Animations stop when a page is hidden, and go static in Low Power Mode or when the phone runs hot |
| **Integrations** | TMDB, TheTVDB, MDBList, Simkl, TheIntroDB and OpenSubtitles, with a TMDB key built in |
| **Stremio add-ons** | Install any add-on, reorder them, pin sources. AIOMetadata gets its own catalogue picker |
| **Peer-to-peer** | An embedded Rust torrent engine for streams, off by default, Wi-Fi-only option, and it only exists while a stream is open |
| **Jellyfin and Plex** | Your own libraries are offered first, ahead of every add-on |
| **Picture in Picture** | Opens automatically when you leave the app mid-video |
| **Live TV and sports** | A Live page fed by your own Stremio add-ons, with its own TV and Sports views |
| **Pear.pair (experimental)** | Keep profiles, history, library and progress in step across your devices, with no email or password |
| **Watch party** | Play the same title together. Every guest streams it from their own add-ons, or plays the host's stream when the host chooses to share it |
| **Keyboard and pointer** | Shortcuts in the app and the player, a mouse or trackpad that scrolls and scrubs, and a tab bar you arrange yourself |
| **In-app updates** | A card offers new releases, downloads them in the background and hands the IPA to your installer |
| **Downloads** | Save movies, episodes or whole seasons to watch offline, with transfers that continue in the background |
| **Profiles** | Up to eight, each with its own history, library, content filters and stats |

## Features

### Native player

Pear.'s player is built on [AetherEngine](https://github.com/superuser404notfound/AetherEngine). FFmpeg handles the container and VideoToolbox decodes on the GPU, so MKV files, a wide range of audio codecs and embedded subtitles play at roughly the power cost of the built-in player.

A resumed video opens straight at your saved position rather than loading from 0:00 and then seeking.

On top of that:

- Speed from 0.5x to 2x on a slider that snaps to 1x
- ±10 second skips, with rapid taps merged into a single seek so remote files don't rebuffer on every tap
- A seek bar that shows how far ahead is buffered
- Audio track switching, background audio, and automatic landscape for playback
- A favourite audio language (Settings -> Playback) that is picked automatically when a file's tracks load. Commentary and descriptive tracks are used only when nothing else matches, and choosing a track by hand only changes that video
- Video fit from the controls pill: Fit, Stretch, Zoom or Fill. It starts on Fit for every playback
- Lock screen, Control Center and media-key controls, with the title, episode and progress shown as Now Playing
- Autoplay for the next episode
- A controls pill you arrange yourself: pin and reorder Speed, Episodes, Sources, Volume, Video fit, Picture in Picture, Subtitles, Audio track and Next episode
- A loader that shows what a torrent is doing (finding peers, then peers, speed and progress) and a source info card whose episode still fades into the glass

### Skip intro, recap and credits

Skip buttons appear for intros, recaps, credits and previews, using community-verified timestamps from [TheIntroDB](https://theintrodb.org). There's no account or key. For shows it doesn't know, an optional manual button jumps ahead by a time you choose.

### Subtitles

Subtitles come from the file or from OpenSubtitles, with no account or API key. Your preferred language is listed first, then the best file for every other language. The style editor has a live preview and controls size (12 to 72 px), colour, font (System, Rounded, Serif, Mono), weight, edge (none, shadow, outline), background opacity and distance from the bottom. Change it inside the player and it becomes your default.

### Liquid Glass interface

The interface is built for iOS 26. The profile avatar, navigation and player controls use system glass. Title pages have a collapsing hero with parallax, and the title shows as a clear logo when one exists. Episode cards are tinted from the colour of their own still. Pick an accent colour and the whole app follows it live. If a device ever struggles, glass controls can be switched off in one toggle.

On iPad you get a sidebar layout with a poster-panel Home, and iPhone can use the same layout in landscape if you opt in. See **iPad layout** below.

The app's typeface is Archivo, bundled with the app. **Built-in font** in Settings -> Appearance switches back to the system font everywhere.

### iPad layout

On iPad the app switches to a wide layout, borrowed from the desktop app, whenever there is room for it: full screen or a wide split view. Slide Over falls back to the tab bar. On iPhone it is opt-in, in landscape (Settings -> Appearance -> Landscape layout).

- **Sidebar:** your profile and the time sit at the top, then Search and your four tabs as rows (the selected one is a white pill), then Continue Watching, your pinned titles and your add-on catalogues in one scrolling list. It comes in three styles, picked in Settings -> Appearance: **Liquid** floats over the page as glass, **Frosted** is a full-height blurred panel and **Flat** is a solid panel. It narrows to an icon-only strip when the window is small or you scroll. Long-press a poster and choose **Pin to Sidebar** to keep a title there (pins are kept per profile), and Recently Watched and Continue Watching each have a page of their own. Settings is added to the list when it isn't one of your four tabs.
- **Home:** the day's featured titles fill a tall poster panel on the left, with the logo, rating, synopsis and a Details button, and the rows sit on the right. The panel rotates by itself, and a soft colour wash from the current poster sits behind the whole page.
- **Folding poster:** scroll the rows down, or drag one sideways, and the poster panel folds away so the rows get the full width. Scroll back to the top or tap the edge button to bring it back.
- **Edge to edge:** the Home poster and a title's poster draw beneath the glass sidebar. Every other page starts beside it, so nothing slides underneath.
- **Title pages:** the source picker opens as a large glass panel over the whole window, sidebar included, with the title's art and episode on the left and the list of sources on the right. Episode cards and posters are larger.
- **Profile:** tapping your profile in the sidebar opens a floating panel instead of a sheet.
- **Navigation:** each tab and catalogue keeps its own navigation stack and scroll position, and Escape or ⌘[ goes back from any page, as it would with touch or a mouse.
- **Resting animations:** pages that are hidden behind another page, a sheet or the poster fold stop animating.

Settings -> About has a Developer switch, **iPad mode**, that draws the app in a virtual iPad-sized window on an iPhone. It's for layout testing only.

### Battery-aware

A lot of the app is built around keeping battery use low.

- Pages that aren't on screen stop animating. That covers pages hidden behind another page, pages behind a sheet, and everything while the app is in the background.
- In Low Power Mode, or when the phone is running hot, decorative motion switches to static versions. Nothing functional changes.
- Alternate poster artwork only rotates in on an unrestricted Wi-Fi connection.
- Images are downsampled to the size they're shown at. Each URL downloads once however many views want it, and downloads are cancelled when you scroll past.
- Permanent facts like ids, genres and networks are cached on disk forever, so the radio isn't woken to ask again.
- Download progress, the loader and the seek bar are all throttled to what you can actually see.
- The P2P engine is released when you leave the stream, on a memory warning and as soon as the network is no longer allowed. A paused stream keeps its engine so it resumes instantly, and the pacer throttles the swarm to a trickle while it waits.

### Jellyfin and Plex

Sign in to **Jellyfin** (password or Quick Connect) and **Plex** (through Plex's own login page, so your password never touches the app, and every server on the account is offered). When a title is in your own library it's listed above every add-on in the sources sheet, the player's source switcher and next-episode lookup. Files direct-play, one source per version of the file.

Each server also adds "New" rows to Home and joins search. Plex tries its other connections (LAN, remote, relay) if the saved one stops answering. Tokens live in the Keychain and aren't included in backups.

### Stremio add-ons and peer-to-peer

Paste a manifest link and the add-on is in. Drag to reorder, switch off without removing, reload, open the add-on's setup page, or swipe to remove it. The order you set controls Home rows, search and sources. Add-on URLs are never shown in full, because debrid links carry API keys.

Swipe a source to **pin it to the top for that show**. Pear. remembers it and prefers the same source for the next episode.

**Remembered per network.** A pin is saved for the network you are on, so a phone hotspot can use a lighter source than your home Wi-Fi, and a pin made on one network doesn't follow you to another. Pins made before this existed (or while the switch is off) still apply wherever a network has none of its own. Settings -> Playback -> Networks lets you name networks, sort them into categories and switch between them (also from the Quality menu). iOS only shares the Wi-Fi name with apps that have a special Apple permission, which LiveContainer and free sideloaded builds don't get, and it hides the router's MAC address. Such builds only see the router's local address, so if two networks share one, pick the right one yourself.

**Filter by quality.** The Sources list (on the title page and in the player) has a **Quality** menu next to the add-on filter. Pick one or more of 4K, 1440p, 1080p, 720p, SD or Unlabelled, and/or HDR / Dolby Vision. Add-ons only describe streams in text, so the sizes are read from tags like "1080p" or "4K" in each stream's name. The choice is saved per network too, so you can keep 720p on the hotspot and 4K at home.

**AIOMetadata** support is built in. These add-ons can serve dozens of catalogues, so none are shown until you pick them on a dedicated screen. They then get Home rows, and their genres and title logos enrich Pear.'s themed rows.

For torrent sources, Pear. has its own engine: a Rust core built on [librqbit](https://github.com/ikatson/rqbit). It's off by default, and when it's off torrent sources are hidden and nothing P2P starts. There's a Wi-Fi-only option that ends the stream the moment you leave an allowed network. The engine exists only while a P2P stream is open. A paused, backgrounded or interrupted stream keeps its engine, so resuming is instant and the buffered pieces are still there. There is no idle timeout: the engine and its cache are released when you leave the stream, on a memory warning, or when the network is no longer allowed. When a source gives a file index (Torrentio does), the torrent starts on that file straight away instead of waiting for the metadata, and the engine announces to more trackers than before.

> Torrent streams connect directly to other peers, so they can see your IP address. Use a VPN. Nothing runs until you play a P2P stream.
>
> In a watch party a torrent is shared only as the same release, never as a link, and a guest can play it only when peer-to-peer is on for them. With **Share my stream** on, the guest needs no add-on for it.

### Live TV and sports

The **Live** page lists live channels and matches from your Stremio add-ons. Any installed add-on that declares a `tv` catalogue (or an `events` / `sports` one) shows up there instead of on Home, with a **TV | Sports** switch, chips for each catalogue and its categories, search, and paging for long channel lists. A TV catalogue that offers a "Sports" category also appears under Sports.

Tap a channel or match to see the streams your add-ons have for it, then play it in the same native player. Live viewing is never written to history, Continue Watching, your library, Simkl or presence, and there are no resume points, intro lookups or subtitle searches for it. Pear. ships no channels of its own: with no live add-on installed the page says so and links to Add-ons.

### Customisable navigation bar

Settings -> Navigation bar picks which four destinations sit in the tab bar and in what order, from Home, Explore, Library, Live, Downloads and Settings. Search stays on the right. Changes apply with Save, the sidebar on iPad follows the same order, and the choice is kept per device (it is included in a settings backup). If Settings isn't one of the four, it is in the profile sheet.

### Keyboard, mouse and trackpad

Pear. works with a hardware keyboard and a pointer (mouse or trackpad).

- **Go menu:** ⌘1 to ⌘4 open the four tabs in the order you set, ⌘F opens Search, ⌘[ goes back and ⌘R reloads. Escape also goes back.
- **Player keys:** Space or K plays and pauses, ← and → (or J and L) skip 10 seconds, Shift with an arrow skips 30, ↑ and ↓ change the volume, M mutes, C toggles subtitles and Shift+N plays the next episode.
- **Rebind or unbind keys:** Settings -> Playback -> Keyboard shortcuts lists every player shortcut. Open one to remove a key (to free "M" or the arrows for something else), record a new key with a hardware keyboard, or reset it. A key does one thing, so giving it to a shortcut takes it from the one that had it. A switch at the top turns the player's shortcuts off entirely; Escape always closes the player.
- **Player pointer:** a click plays or pauses, moving the pointer brings the controls back, and the wheel or trackpad changes the volume (vertical) or seeks (horizontal). Touch behaves as it always did.
- **Click-drag scrolling:** with a mouse or trackpad you can click and drag any row or page to scroll it, like a finger.

### Pear.pair (experimental)

Pear.pair keeps your devices in step. There is no email and no password: an account is a recovery key that you keep safe.

- **Make an account** from Settings -> Pear.pair. You get an account ID and a recovery key, and the key is shown only once.
- **Add another device** with an 8-character pair code from a device that's already signed in (it works once and expires after five minutes), or with the account ID and recovery key.
- **First sign-in on a device that already has data:** choose to merge (the newer record wins) or to replace this device's data with the account's.
- **What syncs:** the profile list, watch history, libraries, playback position and watch time. Turn on **Sync settings** to share add-ons, API keys, subtitle and audio choices, appearance, playback settings and each profile's content filters. That switch is off by default.
- **What doesn't:** the Simkl login, Pear.pair's own credentials, the P2P switch, glass controls, the landscape layout and your navigation bar.
- **When:** edits go out a few seconds after you make them, playback position about once a minute and straight away on pause or close, and the app pulls changes every ten minutes. An edit made offline is sent when you're back online, even across a restart.
- **Devices:** the list shows every device on the account, and you can remove one. Signing out keeps the data on this device. Deleting the account removes it from the server and from every device's sign-in, and each device keeps its own data.
- **Free-plan limits:** if the service's daily quota runs out, sync pauses until 00:00 UTC and picks up again by itself.

Choose where each profile's library lives in Settings -> Library: **On this device**, **Pear.pair** or **Simkl**. A Pear.pair library is the local library kept in step across your devices. Simkl can be imported into it one way, and nothing is ever sent to Simkl from it.

> With Sync settings on, add-on addresses and API keys are stored on the Pear.pair server and are not end-to-end encrypted. Pear.pair is experimental: keep a backup of anything you can't lose.

#### Currently watching

When another device on your account is playing something, Home shows a card for it at the front of Continue Watching with a green badge naming the device. The position moves along while it plays. Tapping it opens the title at that episode, and the player starts at the live position. Presence is sent only while a device is playing (every 15 seconds, and at once on a pause) and is held in memory on the server. Live TV is never announced.

### Watch party

Watch party plays one title together. The host picks what plays, and each guest plays it on their own device with their own add-ons. The party shares a description of the title, not a stream link, so debrid links stay yours.

The host can switch on **Share my stream** (off in every new party) so guests play the exact same file, with or without add-ons. This depends on the add-on that provides the stream and may not work with all of them. Jellyfin, Plex, live, downloaded and local-network streams are never shared. A shared link uses the host's account, so only use it with people you trust.

- **Start or join** from Settings -> Watch party, from the card on the profile page, or from the **Watch Party** action on a poster. The host shares a six-character code, and guests enter it with a name. No account is needed.
- **Finding the stream:** each guest's device picks the same add-on and release as the host's if it has it, then the same torrent (only with P2P on), then the guest's pinned source for the show, then the first playable stream from any add-on. The player says which source it chose and why when nothing matches.
- **Staying in sync:** the room keeps one clock. A guest within 0.4 seconds is left alone, a small gap is closed by nudging the speed by 4%, and a gap over 2 seconds jumps to the room's position. Seeks and speed changes from the host reach everyone.
- **Host controls:** lock the party so nobody new can join, approve guests' play and pause requests automatically or one by one, and see who is in the room and who has dropped offline.
- **Guests** can ask the host to play or pause and can suggest a title from its page. The host opens a suggestion with **Watch this**.
- **Connection:** a dropped connection is retried with a growing delay, and coming back to the app reconnects at once. A party ends when the host ends it, removes you, or leaves it paused for a long time.

### Updates

Pear. checks the GitHub releases a few seconds after launch and every six hours while it runs. A release counts as an update when its version number is higher than the app's and it has an IPA attached. A card then downloads the file in the background with a progress bar, and checks its SHA-256 when the release provides one. On a cellular or Low Data Mode connection it waits until you say so. **Update now** hands the IPA to the share sheet so you can pick LiveContainer, SideStore, Files or whichever app installs it, because iOS can't replace an app by itself. **Later** hides the card until the next launch. Nothing shows when you're up to date, offline, or a background download fails.

### Profiles

Up to eight profiles, each with its own watch history, local library, content filters and statistics. Give a profile a colour and icon, or let it use your Simkl name and picture.

Content filters are per profile, so a kids' profile can hide what yours doesn't. There are fourteen categories to switch off: Anime, Cartoons & animation, Kids & family, Documentaries, Reality TV, Talk shows & news, Soap operas, Horror, Romance, Asian film & TV, Indian & South Asian, Other foreign-language, Music & musicals and TV movies. Hidden titles disappear from Home, Explore, recommendations, themed rows and "See all" pages. Continue Watching and your library are never filtered. Most titles are classified from data they already carry, and the rest cost one cached TMDB lookup, ever.

### Profile stats

Each profile page turns your history, library and real playback time into stats:

- Titles watching, saved and completed, and episodes seen
- Total watch time, split into shows and movies, with a daily average
- Your genre mix, weighted by time spent, so a long series counts more than a short film
- How recent your watching is, and the median year of what you watch
- Your favourite time of day and peak hour

### Picture in Picture

A PiP button sits in the player, and leaving the app mid-video opens the floating window automatically. It's built on the native player layer, so it wraps what's already on screen. PiP isn't available for software-decoded AV1 and VP9. It can be switched off, which also removes the button.

### Downloads

Pear. can save videos to your device so you can watch without a connection.

- **What you can download:** a movie, a single episode, or a whole season. Long-press a movie's Play button, an episode or a season and choose Download. You can also open the sources sheet in download mode and pick the exact source you want.
- **Whole seasons:** every episode that has aired is queued in order and downloaded one at a time. Each episode's link is resolved right before it starts, so nothing goes stale while it waits. Later episodes reuse the same add-on and release as the rest of the season where they can, then your pinned source.
- **Background transfers:** downloads run on a background session, so they keep going when you leave or close the app, and iOS wakes Pear. when they finish.
- **Control:** pause, resume, retry or cancel each item, or pause everything at once. The speed readout updates live and says "Stalled" if a transfer stops sending data.
- **Storage:** the Downloads page groups everything by show and season, and shows how much space it uses and how much is free on the device. It's reachable from your profile.
- **Badges:** episodes show their download state on the episode card, so you can see what's saved, queued or failed.
- **Playback:** downloaded files open in the same native player, and share watch history and resume points with online playback.
- **Offline start:** if you launch with no connection, the app opens on Downloads with a banner to switch to the full app once you're back online. It never switches by itself, so it won't interrupt anything you're watching.

Downloads need a plain HTTPS file link. Torrent (P2P) streams can't be downloaded, and neither can HLS playlists, since they aren't a single file.

### Integrations

TMDB is built in, so trending, Explore, recommendations, episode thumbnails and logos work from the first launch, and you can add your own key if you want to. Simkl sign-in is a PIN: tap Connect and enter the code at simkl.com/pin, with no app registration. MDBList adds ratings and your lists, and TheTVDB fills in missing episode art and logos.

| Service | What it does | Key |
|---|---|---|
| TMDB | Metadata, posters, trending, recommendations, trailers, logos, skip-intro matching | Built in, or your own |
| TheTVDB | Extra episode art and title logos | Optional (plus a PIN for subscriber keys) |
| MDBList | IMDb, Rotten Tomatoes, Metacritic and Letterboxd ratings, plus your lists on Home | Optional |
| Simkl | Sign-in, library, history, sync | PIN login |
| TheIntroDB | Skip intro, recap, credits | None |
| OpenSubtitles | Online subtitles | None |
| Metahub | Fallback title logos | None |
| Jellyfin and Plex | Your own libraries | Your account |

### Discovery

Home shows themed collections like "Small-Town Secrets" and "K-Drama Fever". There are about 65 themes. Each day brings a fresh slate of ten: five on Home, three on Explore and spares in case a theme comes up empty. Nothing repeats until every theme has had a turn, consecutive days never overlap, and Home and Explore never share one.

The Home hero is a carousel of trending movies and shows that changes daily. Explore has a Movies/Shows switch, genre chips, a year picker and sorting by Popular, Top rated or Newest. Titles can also rotate through alternate posters and backdrops.

### Library: this device, Pear.pair or Simkl

Each profile chooses where its library lives. **On this device**, it keeps its own history and watch time and never contacts Simkl. With **Pear.pair**, that same library is kept in step across your devices, and Simkl can be imported into it one way. With **Simkl**, your Simkl lists are the library and playback is scrobbled. Sync merges the two and never deletes anything on either side.

## Everything else

**Home**
- Continue Watching reopens the show on the episode you were on, and UP NEXT cards offer the next episode once it has aired
- "Because you watched…" recommendations, trending movies and shows, and your MDBList lists
- Add-on catalogues in your order (a 12-row cap, with hidden catalogues skipped before it counts)
- Touch and hold any row title to hide it
- "See all" pages with endless scrolling, grouped by release year
- If a refresh fails, the page keeps what it was showing instead of blanking

**Search**
- Add-ons are asked first (they return IMDb ids), then TMDB fills the gaps, and your media servers are searched too
- Optionally apply your content filters to search results

**Title pages**
- Ratings from IMDb, Rotten Tomatoes, Metacritic, Letterboxd and TMDB
- Year, runtime, genres, network or studio, cast and an expandable synopsis
- A season and episode browser with the best-rated episode of each season marked, and unaired episodes greyed out with their date
- Trailers & Extras in an in-app viewer, and a "More like this" row that respects your filters
- Sources stream into the sheet as each add-on answers, with a dropdown to narrow to one add-on
- Mark watched or unwatched for a title, a season or "everything up to here"

**Settings and backup**
- Settings is a menu of pages: Sync & sharing (Pear.pair, Watch party), Sources & content (Integrations, Add-ons, Content, Library), App (Appearance, Navigation bar, Playback, Peer-to-peer) and Data & info (Backup, About)
- One Integrations screen for every service
- Export and import as a file, or copy and paste through the clipboard as a fallback. It covers keys, add-ons, appearance (including the font), navigation bar, playback, audio and subtitle settings, profiles, pinned sources and content settings, with watch history, libraries and sidebar pins optional. The Simkl and Pear.pair logins are not included, and clipboard copies clear after five minutes
- About shows the version and the Developer **iPad mode** switch
- Keychain storage with a sandbox fallback for sideloaded and containerised installs such as LiveContainer, so you aren't logged out on every launch

**Little touches**
- The launch animation, where the P turns into a face, winks and settles into the "pear." wordmark, with a playful line under it that changes every launch, and a looping version while a stream opens
- Optional network icons on posters and logos in place of title text
- Portrait by default, with landscape unlocked for the player

## First launch

A short setup that you can skip at any step: welcome, profile (sign in with Simkl or type a name), accent colour, content filters, Home rows and an add-on link, and optional API keys. All of it can be changed later in Settings. Anyone updating from an older build never sees it.

## Build it

You'll need Xcode 26, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and Rust from [rustup](https://rustup.rs). The project links the P2P engine, so build it once even if you never turn P2P on.

```bash
# build the Rust engine into Vendor/P2PCore.xcframework
cd p2p-core && make xcframework && cd ..

# generate the Xcode project from project.yml
xcodegen

open MediaHub.xcodeproj
```

Run it on an iOS 26 simulator or device. For an unsigned IPA, run the manual **Build IPA** workflow from the GitHub Actions tab. It builds the Rust core with a Cargo cache (keyed on the Rust compiler version, so a runner update doesn't leave a stale cache behind), runs XcodeGen, builds Release and uploads `MediaHub.ipa`. The player engine is pinned to AetherEngine 7.87.0 in `project.yml`.

| | |
|---|---|
| Display name | Pear. |
| Bundle ID | `com.mediahub.pear` |
| Version | 0.1.4 (build 1) |
| Deployment target | iOS 26.0 |
| Devices | iPhone and iPad |

### Releasing an update

The in-app update card reads the releases of the repo set in `UpdateConfig.repo` (`MediaHub/Core/UpdateChecker.swift`). To ship one:

1. Raise `MARKETING_VERSION` in `project.yml`. The app compares its own version with the release's.
2. Publish a GitHub release whose tag is only the number, such as `0.1.1` or `0.1.1-Alpha`. A tag with a `v` in front isn't read as a version.
3. Attach the IPA. A release without one is ignored, and a SHA-256 in the release is checked after the download.

A release is newer than the pre-release of the same numbers (`0.1.1` is newer than `0.1.1-Alpha`).

## Code layout

```
MediaHub/
  MediaHubApp.swift   app entry, theme, root view, Go menu
  Core/               API clients, stores, models, caches, content rules, navigation config, update checker
  Features/           SwiftUI screens (Live, settings pages, sidebar, player input)
  Servers/            Jellyfin and Plex backends
  P2P/                Swift side of the torrent engine
  Pair/               Pear.pair: account, sync, presence, synced settings
  Party/              Watch party: protocol, session, drift control, host and guest players
  Cloud/              Base URLs and the JSON client for the Pear cloud service
  Resources/Fonts/    Archivo, registered at launch
p2p-core/             Rust crate (librqbit + UniFFI)
docs/                 Screenshots and the presence contract
.github/workflows/    Build IPA
project.yml           XcodeGen definition
```

Jellyfin and Plex plug in as synthetic add-ons (`Addon.server`), so pins, filters, the player and Home need no special cases for them. Live TV needs no backend of its own: it recognises which installed add-ons declare a live catalogue (`LiveCatalogs`). Pear.pair and watch party both talk to one cloud service whose address is in `CloudConfig`, and `docs/PRESENCE_CONTRACT.md` describes the "currently watching" requests the app sends and expects. TMDB lists come back as `tmdb:<id>` and the IMDb id is only resolved when you open a title, so a list costs one request instead of one per item. A new content category is a case in `ContentCategory` plus its TMDB genre ids, and a new themed row is an entry in `ThemeCatalog.all`.

## Not done yet

- Progress isn't reported back to Jellyfin or Plex
- No transcoding, and no external subtitle tracks from Jellyfin or Plex
- Downloads need a plain HTTPS file link. Torrents and HLS playlists can't be downloaded
- Jellyfin and Plex titles are matched by IMDb id, so a title without one won't be found
- PiP isn't available for software-decoded AV1 and VP9
- Pear.pair is experimental. Sync can be incomplete or change between versions, and it depends on a hosted service with daily free-plan limits
- Watch party and Pear.pair need a connection to that service, and a party's guests need a playable source for the title in their own add-ons
- Live TV needs an add-on that serves it, and live viewing has no history, resume points, skip-intro or subtitle search

## Credits and licences

- [AetherEngine](https://github.com/superuser404notfound/AetherEngine), the player engine. LGPL, with an App Store exception for the engine's own code.
- FFmpeg and codecs, bundled through [FFmpegBuild](https://github.com/superuser404notfound/FFmpegBuild) and built without GPL or version-3 options. FFmpeg is LGPL-2.1-or-later, dav1d is BSD-2-Clause, zimg is WTFPL and libzvbi is LGPL-2.0-or-later. Full licence texts and the exact build source are in that repository.
- [librqbit](https://github.com/ikatson/rqbit), the BitTorrent engine behind optional P2P. Apache-2.0. It's bridged with UniFFI (MPL-2.0) and uses Tokio and Hyper (MIT).

- [Archivo](https://github.com/Omnibus-Type/Archivo), the bundled typeface, under the SIL Open Font License 1.1.

The services above are used through their public APIs under their own terms and aren't open source. This product uses the TMDB API but is not endorsed or certified by TMDB. Metadata is provided by TheTVDB. Pear. isn't affiliated with TheTVDB, MDBList or Simkl, and Simkl hasn't endorsed it. Service names and logos belong to their owners.
