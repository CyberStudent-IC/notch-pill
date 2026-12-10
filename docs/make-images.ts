#!/usr/bin/env bun
// Regenerates the README images from the app's own renders (needs ImageMagick 7: `brew install imagemagick`).
//   bun build.ts && bun docs/make-images.ts
// Output: docs/images/hero.gif (pill cycling through its looks on a menu bar) and docs/images/looks/<look>.png.
import { $ } from "bun";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";

const root = `${import.meta.dir}/..`;
const bin = `${root}/build/NotchPill.app/Contents/MacOS/NotchPill`;
const out = `${import.meta.dir}/images`;
const tmp = mkdtempSync(`${tmpdir()}/notch-pill-`);
const font = "/System/Library/Fonts/SFNS.ttf";
const W = 1760, H = 180, BAR = 60; // 2x pixels: an 880x90 pt slice of the top of a screen

// Three renders a moment apart, so the voice bars differ frame to frame.
for (const i of [0, 1, 2]) {
  await $`${bin} --snapshot ${tmp}/r${i}`.quiet();
  await Bun.sleep(180);
}

// Backdrop: a soft dusk wallpaper with a translucent macOS menu bar.
const bg = `${tmp}/bg.png`;
const glow = ["(", "-size", `${W}x${H * 2}`, "radial-gradient:#e9a56bcc-#e9a56b00", "-geometry", `+${W / 3}-${H / 2}`, ")"];
await $`magick -size ${W}x${H} gradient:#2b3550-#6d5270 ${glow} -compose screen -composite -blur 0x24 ${bg}`.quiet();
const bar = ["(", "-size", `${W}x${BAR}`, "xc:#ffffff26", ")"];
const text = [
  "-font", font, "-pointsize", "26", "-fill", "#ffffffee", "-annotate", "+40+41", "Finder", "-fill", "#ffffffcc",
  "-annotate", "+140+41", "File", "-annotate", "+204+41", "Edit", "-annotate", "+272+41", "View",
  "-annotate", "+346+41", "Window", "-annotate", `+${W - 180}+41`, "Thu 9:41 AM",
];
await $`magick ${bg} ${bar} -geometry +0+0 -compose over -composite ${text} ${bg}`.quiet();

const looks = ["dictation", "transcribing", "teams", "zoom", "other", "volume", "brightness", "battery", "battery-low", "calendar", "playing", "audio", "upcoming", "headphones"];
async function frame(look: string, render: number, dest: string) {
  await $`magick ${bg} ${tmp}/r${render}/${look}.png -gravity north -geometry +0+0 -compose over -composite ${dest}`.quiet();
}
await $`mkdir -p ${out}/looks`;
for (const look of looks) {
  await frame(look, 0, `${tmp}/f-${look}.png`);
  // Stills: tight around the pill (plus a little menu bar each side) so they read at table width.
  const cw = 640;
  await $`magick ${tmp}/f-${look}.png -crop ${cw}x96+${(W - cw) / 2}+0 +repage ${out}/looks/${look}.png`.quiet();
}

// Hero: dictation with moving bars, then transcribing, a Teams call, volume, battery, calendar, music.
const seq: [string, number, number][] = [
  ["dictation", 0, 30], ["dictation", 1, 30], ["dictation", 2, 30], ["dictation", 0, 30], ["dictation", 1, 30],
  ["transcribing", 0, 110], ["teams", 0, 45], ["teams", 2, 45], ["volume", 0, 110], ["battery", 0, 110],
  ["calendar", 0, 120], ["playing", 0, 120], ["upcoming", 0, 120],
];
const args: string[] = [];
for (const [i, [look, r, delay]] of seq.entries()) {
  const f = `${tmp}/h${i}.png`;
  await frame(look, r, f);
  args.push("-delay", String(delay), f);
}
await $`magick ${args} -loop 0 -resize 50% -layers Optimize ${out}/hero.gif`.quiet();
console.log(`wrote ${out}/hero.gif and ${looks.length} stills`);
