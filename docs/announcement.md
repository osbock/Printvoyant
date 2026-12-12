# Announcement post

A starter for posts about Printvoyant. This is the first one, written for
v0.0.4 (December 2026); the link now points to v0.0.5. Releases are marked
pre-release, so GitHub's /releases/latest link doesn't find them: link the
version. Before reusing it, update the release link, the
tested printers and the TestFlight status. Screenshots to attach are in
[screenshots](screenshots).

---

I made a thing folks here may find useful. Announcing PrintVoyant!

I have 4 3d printers from 3 brands. Also, I've transitioned off of Bambu
network, and with that you lose the remote monitoring in their app, but
anyway, who wants 3 apps. I mostly like to look in on my 3rd floor prints from
lower down in my house so I didn't go to a lot of effort to make it work on
the internet, though Tailscale works.

I wanted to keep it simple so it:

1. has camera views if the printer has one
2. can tell you printer sensor status and job status
3. Show configured/loaded filaments
4. browse files on the printer and
   - A. Start/pause/resume/cancel jobs
   - B. Delete files

It's written in Flutter, and I have binaries built for Android, MacOS, and
TestFlight for IPad and IOS. It currently supports Klipper (U1 tested) Bambu
(X1C and A1 Mini tested) and Prusa (Mk3.9 tested.) MacOS and Android can be
installed from the release page, and if you want to try it on iOS let me know
and I'll put you in the testflight testing group (I'll have a public link in a
few days.

It's free (if you'd like to buy me a coffee, there's a Ko-fi link on the About
screen in the Android and Mac versions) and open source (GPL3)

https://github.com/osbock/Printvoyant/releases/tag/v0.0.5
