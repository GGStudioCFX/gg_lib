# Language

What Script Studio speaks, and how to translate it.

[← back to the README](../README.md)

---

## Setting it

Script Studio → **General** → **Language**.

The list offers every language gg_lib ships a file for. Each GG script brings
its own `locales/<code>.json` for the same codes, so one choice here switches the
Studio and every script at once.

The choice is a setting like any other: it lives in your database, it applies
live, it survives an update, and only somebody who can already edit settings
can change it.

### What ships

| | | |
| --- | --- | --- |
| `en` | English | built in |
| `ru` | Русский | translated |
| `de` | Deutsch | translated |
| `es` | Español | translated |
| `fr` | Français | translated |
| `nl` | Nederlands | translated |
| `pl` | Polski | translated (new in 1.1.5) |
| `pt-br` | Português (Brasil) | translated |
| `lv` | Latviešu | translated |
| `ja` | 日本語 | translated |
| `zh-cn` | 简体中文 | translated |

Arabic is deliberately absent. It reads right to left, which is a layout job
across every panel rather than a translation, and half a mirrored menu is worse
than an English one.

Anything a translation has not covered stays in English, which means a half
finished translation is a working one — and a gg_lib update that adds new
strings never leaves a language full of blanks.

---

## Translating

Every string lives in `locales/<code>.json`. `locales/en.json` is the source;
it is generated from the strings the editor actually ships with, so it is
always complete and always current.

**Start a new language:**

```
node tools/locales.mjs --new fr
```

That writes `locales/fr.json` with every key in place and **nothing in any of
them**:

```json
{
    "access_close_hint": "",
    "access_copy": "",
    ...
}
```

Empty rather than a copy of English, on purpose. English sitting in a French
file looks translated at a glance, and later nobody can tell which lines were
done and which were never touched. An empty value is unambiguous: what is
filled in is what is finished.

Translate the values, leave the keys alone, and add a line for it in
`core/shared/locale_names.lua` so the picker can name it.

**After a gg_lib update adds strings:**

```
node tools/locales.mjs --sync
```

New keys arrive empty in every language, keys nothing uses any more are
dropped, and not one translated line is touched. That is the whole cost of a
release — no merging, and nothing to redo per script.

**Check what is left:**

```
node tools/locales.mjs
```

```
en: 497 strings
de: 0/497 translated (0%)  -- not offered in the menu until 25%
  497 still to do
fr: 358/497 translated (72%)
  139 still to do
```

It never writes to a translation. A tool that "fixes" a language by filling it
with English is a tool that quietly un-translates things.

A language is read once and kept, so a file edited while the server is up is
picked up on the next restart.

---

## The one rule

`%s` is a placeholder, filled in order with a number or a name. A line that
loses one — or has them in an order that no longer matches — renders with a
hole in it, and nothing errors. `tools/locales.mjs` reports any line whose
count of `%s` does not match English, and the test suite fails on it.

```json
"updates_running": "Running %s",
"updates_out": "%s is out"
```

Where a language needs a different word order, move the whole clause rather
than the `%s`:

```json
"home_ends_in": "Ends in %s"
```

---

## Adding a language to the list

`core/shared/locale_names.lua`:

```lua
{ code = "fr", label = "Francais" },
```

Endonyms, the way the language's own speakers write it (`Latviešu`, `日本語`).

A line here with no file shows nothing; a file with no line here loads but
cannot be picked. Both are needed.
