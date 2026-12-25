# mojopulse.io

The website of Mojo Pulse. Plain HTML, no build step, no framework. The pages load nothing from other companies' sites.

```
site/
├── index.html          the home page
├── pulse.css           styles, used by every page
├── pulse.js            films, tabs, download links, copy button
├── tools/<name>/       one page for each part of the app (18)
├── privacy/            what the app sends, to whom and when
├── sitemap.xml         every page is listed here
├── media.json          where each film and picture is on the live site
├── favicon.svg
└── assets/
    ├── m/              films and pictures; every one has a -phone (or phone) close-up;
    │                   the README of the repository uses three of them
    ├── share.jpg       the picture shown when someone shares a link
    └── icon.png, icon-512.png
```

## At every release

Change `version` at the top of `pulse.js`. It sets the download link on every page. Change the number
after `pulse.js?v=` in every page too: browsers keep the script for 7 days, and a new number makes them fetch it. Check the download size in the
end section too ("About 20 MB"). If `pulse.css` changed, do the same with the number after `pulse.css?v=`.

## Changing a page

- The header, the end section and the footer are the same on every page. Change one, change all.
- A new page also goes into `sitemap.xml`, and needs a link from the home page.
- Say only what the app does. If the app starts to contact something new, `privacy/` changes in the same release.
- `pulse.css` and `pulse.js` are kept by browsers for 7 days. After a big change, give them a new name, so nobody sees
  a new page with old styles.
- A new look or a new page needs a mockup that the owner has approved.

## Films and pictures

They show the real app with made-up data. Never use a picture of a real Mac's network, processes or files. A debug
build draws them without opening a window: `MojoPulse --film <folder> <scene> …`, with the scenes in
`Sources/MojoPulse/Window/FilmScenes.swift` and single pictures as `still=<page>:<state>`. Some states without made-up data
draw this Mac instead, so look at every picture before using it.

## Looking at it on your Mac

```sh
python3 -m http.server 4321 --directory site
```

## Putting it live

The site runs on Maestro Sites (site 20, `mojopulse`), for mojopulse.io and www.mojopulse.io. An upload is public at
once. Read the site's brief there first.

1. New or changed films and pictures go into the site's media library. Put their addresses into `media.json`.
2. `scripts/site-bundle.py <new folder>` makes the folder to upload. It points the pages at the media library and
   leaves out what the host makes itself (`robots.txt`, `sitemap.xml`).
3. Upload that folder with `initiate_site_upload` (mode `replace`) and look at the live pages.

`deploy-ec2.sh` and `deploy.sh` are from the old servers and no longer reach the site.
