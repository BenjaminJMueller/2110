# 2110 Studio – Quick Guide

[Deutsch](../05-Nutzeranleitung.md)

For anyone who wants to watch and listen to Blackmagic ST 2110 devices on a Mac. No programming knowledge needed.

## Install (once)

1. Double-click `2110-Studio-….dmg`.
2. Drag **2110 Studio** onto **Applications**.
3. Open the app from Applications. If macOS says the app cannot be verified, click **“Open Anyway”** in **System Settings › Privacy & Security**. This is only needed the first time.
4. If macOS asks about the **local network**, please allow it. Without this permission the app finds no devices and receives nothing.

The app follows the system language and appears in English or German.

## Watch and listen

1. Connect the Mac to the ST 2110 switch with a 10GbE adapter (for example a Thunderbolt one) and a network cable, or directly to the “10G Ethernet” port of the 2110 IP Converter 3x3G.
2. Open the app.
3. The Blackmagic inputs appear on the left under **“On the Network”**, for example “Studio Converter – SDI 1”. Click one.
4. Picture and sound now play. In the bar at the bottom a green check mark shows “Receiving, PTP-synchronized” or “Receiving, time-aligned”.

| Control | Function | Keyboard |
|---|---|---|
| Play/Stop | playback | Space, ⌘↩ |
| Headphones menu | channel pair (1+2, 3+4 …), single channel or custom pair | ⌘[ / ⌘] |
| Speaker symbol, slider | mute, volume | M, ⌘↑ / ⌘↓ |
| Hi-fi symbol | audio output device (default: system output) | |
| Wave symbol | video scopes below the picture: waveform, RGB parade, vectorscope, histogram | |
| Speech bubble symbol | captions in the picture, as soon as the stream carries any | |
| Arrows or double-click on the picture | full screen (Esc exits); the toolbar appears at the top edge | ⌃⌘F |
| Second Display (toolbar) | full-screen picture on a monitor or projector, controls stay in the main window | ⌘⇧B |
| Diagnostics (toolbar) | formats, packet loss, synchronization, PTP, recording | ⌘I |
| Mode | Receive, Send, Analyze | ⌘1, ⌘2, ⌘3 |
| Help (menu bar) | introduction “How ST 2110 Works” | |
| Settings (toolbar) | appearance, network, synchronization, audio, NMOS, address ranges | ⌘, |

The level meter shows all channels in dBFS: green up to −18 (alignment level), yellow up to −9 (permitted maximum per EBU R 68), red above. Monitored channels are outlined.

## Video scopes

The wave symbol in the bar shows scopes below the video. They measure the received 10-bit signal, not the picture on the screen. Below them are the range of the luma values and the share of pixels outside the RGB range. Full screen and the second display show only the video.

## Timecode, captions and AFD

If the source includes an ST 2110-40 stream, the app receives it too. The timecode appears in the bar if the window is wide enough, all ancillary data under **Diagnostics › Ancillary data**: captions (CEA-608, OP-47 teletext), picture format (AFD) and the data types present. This happens automatically with NMOS sources; with SDP files, drag the ancillary data SDP into the window as well or enter it under “Ancillary data” in the “New Source” window.

## Output on a second display

Connect a monitor or projector and choose “Extend” (not “Mirror”) in *System Settings › Displays*. In the toolbar choose **Second Display** and pick the display. It shows only the video picture, full screen, without a pointer, in the correct aspect ratio with black bars. Play, channels, volume and diagnostics stay in the main window. ⌘⇧B turns the output on and off (last used display). If the display is disconnected, the output turns off.

## Send

Choose **Send** in the toolbar (⌘2). Pick a test pattern, lip-sync test, video file or camera on the left or in the “Source” card, set format and destination, then click **Start Sending** (⌘↩). Under “Receivers” you can connect a Blackmagic output directly; otherwise select the 2110 Studio stream on the device. Under “Simulate errors” you can set packet loss and audio offset to show their effect. Details: [Sending](sending.md).

## Analyze

**Analyze** (⌘3) opens pcap or pcapng captures (for example from Wireshark), also with ⇧⌘O or by dragging them into the window. While receiving, **Diagnostics › Capture › 10 s** makes a capture and opens it right away. The streams found are listed on the left; on the right are key figures, findings and a chart. **Compare sources** captures two sources together and measures delay and differences, for example before and after a device. Details: [Analysis](analysis.md).

## Appearance

Light, Dark or System: Settings (⌘,) › General. The video picture stays the same.

## If no source appears

* **“Add Device by Address…”** (plus menu): enter the IP address of the 3x3G. It is shown on the device’s LCD menu under Setup › Network.
* Or drag an **SDP file** into the window. Separate video and audio SDPs can be dragged in together, or assigned to the **Video SDP** and **Audio SDP** fields in the “New Source” window.
* Under **Settings › NMOS & Addresses** you can scan an address range (for example `192.168.10.1-254`).

Recently used sources appear under “Recently Used” the next time you start the app; the × shown on hover or the Delete key removes them, ⌘Z brings them back.

## If there is no picture

The app shows in the picture and below the bar what it has **measured** (for example “No data received”) and what the cause **probably** is (marked “suspected”). Common causes:

| Message | What to do |
|---|---|
| Possibly the wrong network interface | Settings › Network › choose the interface in the Blackmagic devices’ network |
| Wi-Fi selected | use a wired connection (10GbE) |
| Sender is turned off on the device | click **Turn On…** below the picture. Blackmagic converters partly ship with their senders turned off; the display then shows “N/C”. |
| The 3x3G display shows “N/C” | the 3x3G needs a **10 Gbit/s connection**. At 1 or 2.5 Gbit/s it does not send. Use a 10GBASE-T module in the switch; then turn on the sender below the picture. |
| Connection too slow for this stream | smaller format on the source device (1080p25 instead of 1080p50/60) or a faster connection. Also check the switch ports: a 1 Gbit SFP module limits the link to 1 Gbit/s. |
| No data received | check IGMP snooping with a querier on the switch; is the sender active? Is Local Network access allowed? |
| Interlaced (1080i) | received and converted to frames for display. If the picture still shows errors, set the camera or switcher to **1080p25** or **1080p50** |
| RGB 4:4:4 not supported | set the source device to YUV 4:2:2 |
| Playing without PTP | picture and sound stay in lip sync; only the alignment to the studio clock is missing |

For feedback: **Diagnostics › Copy Report** and send the text to the person looking after the setup.

## Demo mode

**“Test Pattern and Tone”** (sidebar, under “Try It”) shows color bars and a tone tick once a second, together with a white flash. The top left corner says “Demo without network”. This lets you check display, sound and controls without a network.

## For teaching: preview vs. synchronized

Under Settings › Synchronization you can choose “Simple preview”. Each stream is then played as it arrives. With a flash-and-beep test signal, Diagnostics shows that picture and sound are then **not** in lip sync; in “Automatic” mode they are.
