# autovertical

KOReader plugin for [koreader-tategumi](https://github.com/m-tky/koreader-tategumi) that turns on "Vertical reading" by itself for Japanese books.

## The problem

koreader-tategumi keeps "Vertical reading" per book. "Save document settings as default" does not include it, and "Reset document settings to default" turns it off, so every Japanese book needs it turned on by hand, again after each reset. This matters most with embedded styles off, when books do not get their own vertical layout.

## What it does

When an EPUB is opened for the first time, or after its settings are reset, it reads the metadata and turns vertical reading on if the book's language is Japanese, unless the book declares left-to-right page order (as horizontal Japanese books do). It acts before the first render, so the book only lays out once. Books that were already opened keep their setting, and turning vertical reading off in a book sticks.
