# Pictures, video, audio and files in a Qto doc

A Qto doc (**Docs (Qto)**, `/workspace/docs`) can hold pictures, video,
audio and any other file next to its text. The files are kept in your
workspace's own private storage, and only people who can read the doc can
open them.

## Insert a file

Click into a paragraph of the doc, then use one of these:

- **Insert picture**, the control beside the paragraph in focus. It opens
  the file picker for any file, not only pictures.
- **Paste** a file you copied.
- **Drag and drop** a file onto the paragraph.

The file is uploaded and a line like `![caption](/v1/workspace/doctree/...)`
is written where the cursor was. That line is the file in the doc: delete it
and the file is no longer shown. Write a caption between the brackets.

A section's **Add image** takes a picture only (PNG, JPEG, GIF or WebP).

## What you can insert, and how big

| kind | types | at most |
|---|---|---|
| picture | PNG, JPEG, GIF, WebP | 5 MiB |
| video | MP4, WebM | under 32 MiB |
| audio | MP3, M4A, OGG, WAV | under 32 MiB |
| any other file | for example a PDF or a spreadsheet | under 32 MiB |

- Every file counts against your workspace's 10 GiB file quota.
- A video, audio or other file of exactly 32 MiB is refused: the server in
  front of the hub takes no request that large.
- Programs and scripts (such as `.exe`, `.js` or `.sh`) are refused. The
  editor checks the name, the size and whether the file starts like a
  program before anything is sent.
- A picture, video or audio file whose contents are not the type it says is
  refused by the hub after the upload; the editor then shows why.
- SVG and HTML files are never shown as pictures; they are stored as plain
  files.

## Enlarge a picture, video, diagram or code block

Click a picture, a video, a diagram or a code block in a doc to see it on
the whole screen. On a phone, one tap does the same.

- **A picture or a video** opens in the same viewer as the blog's
  pictures. A picture shows at its own size, or smaller to fit the screen,
  never stretched; **Actual size** shows it 1:1. The arrows (or a swipe,
  or the arrow keys) go to the doc's previous and next picture or video. A
  video plays there with its own controls, from where it was. A click on
  the video's control bar in the doc plays, pauses or seeks it there
  instead.
- **A diagram** is drawn as large as the screen allows without changing
  its shape.
- **A code block** keeps its lines, wraps long ones instead of scrolling
  sideways and uses a larger font; a long block scrolls down inside the
  view.

- **Close**: press Esc, go Back, click the dark area around it or click
  the X.
- **Edit a code block**: click **Edit the code block** in the enlarged
  view, or press Enter on the block. A click on the block's top bar (its
  language) also opens its editor.
- **Edit a diagram**: click **Edit the text** in the enlarged view, or
  click (on a phone double tap) the text beside it.
- To edit the text around a picture, click the text, not the picture.

## Who can open the files

Whoever can read the doc can open its files; nobody else can. The check is
the doc's own, made again every time a file is opened, so sharing, unsharing
or locking the doc to one person changes who can open its files.

Video and audio play through a **5-minute link** that the app asks for
after that check:

- While a player is open, the app renews the link before it runs out and
  keeps your place and the paused state.
- While it is valid, the link works for anyone who has it, signed in or not.
  Do not copy a player's link into a message; share the doc instead. The doc
  itself never stores the link, only the line above.
- Someone who loses access gets no new link. A link they already had stops
  within 5 minutes.
- When the file or your access is gone, the player shows **This file is no
  longer available.**

Pictures inserted from a paragraph or with **Add image** are read through
the hub with your session, after the same doc check.

## When a file is deleted

Removing its line, deleting the section or deleting the doc does not delete
the file at once:

- A video, audio or other file that no section of its doc names is deleted
  7 days after the cleanup first finds its line gone (the cleanup runs about
  every hour). Putting the line back before then keeps it.
- A picture that no section names is deleted once it was uploaded more than
  7 days ago, so an older picture can go soon after its line is removed.
- Every file of a deleted doc is deleted 7 days after the doc.
- A doc locked to one person keeps its files.

## Print, PDF and Markdown export

- **Export to PDF** (the doc menu, Outline only) prints the open doc alone:
  its title and every section, with no contents list, never the folder tree
  on the left or the page around it. Pick **Save as PDF** in the print
  dialog; the file is named after the doc's title. Pictures and files print
  as below.
- **Print document** (and **Print** of one section) prints the doc's
  pictures inline, each with its caption ("Figure N:" for a picture of the
  editor's Insert picture or Add image). A picture read by a 5-minute link
  gets a fresh link just before the page prints, so a saved PDF holds the
  picture itself, never a link.
- A video or audio file prints as a card: its caption, its type (for
  example "MP4 video") and its length, read from the file at print time.
  Any other file prints as the same card with its caption and type. No
  player is printed; a file that is no longer available prints "This file
  is no longer available."
- **Export to Markdown** keeps each file's line as written, so the export
  holds the hub path, never a 5-minute link.

## Diagrams

Write a diagram in the Graphviz DOT language as a fenced block tagged `dot`
or `graphviz`:

````
```dot
digraph {
  plan -> build -> ship
}
```
````

The doc shows the drawing; the editor keeps the text. A block Graphviz
cannot read shows **The diagram could not be drawn:**, the error and the
text, so you can fix it. Print and Markdown export keep the text.

On a phone one tap on a paragraph or a code block only reads it: the
drawing stays. A double tap opens its text for editing. With a mouse a
click edits at once.

## Not built yet

- A file card shows no size: no answer of the hub carries it yet.

The design and its build state: `csi-spl-doc/specs/190-qto-doc-media/spec.md`.
