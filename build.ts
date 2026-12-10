#!/usr/bin/env bun
// Build Notch Pill: swiftc -> NotchPill.app -> code sign. No Xcode project, no Apple Developer account.
//
//   bun build.ts              build into ./build/NotchPill.app
//   bun build.ts --install    also copy to ~/Applications and start it at login (LaunchAgent)
//   bun build.ts --uninstall  stop it and remove the app and LaunchAgent
//
// Optional local.json (git-ignored) overrides: {"bundleId": "...", "signIdentity": "...", "label": "..."}.
// A stable signing identity (any certificate in your keychain) keeps macOS permissions across rebuilds;
// the default "-" (ad-hoc) works, but macOS may ask for Microphone/Accessibility again after a rebuild.
import { $ } from "bun";
import { existsSync } from "node:fs";

const root = import.meta.dir;
const local = existsSync(`${root}/local.json`) ? await Bun.file(`${root}/local.json`).json() : {};
const bundleId: string = local.bundleId ?? "io.github.notch-pill";
const identity: string = local.signIdentity ?? "-";
const label: string = local.label ?? bundleId;
const version = (await Bun.file(`${root}/VERSION`).text()).trim();
const app = `${root}/build/NotchPill.app`;
const home = process.env.HOME!;
const dest = `${home}/Applications/NotchPill.app`;
const agent = `${home}/Library/LaunchAgents/${label}.plist`;
const uid = process.getuid!();

if (process.argv.includes("--uninstall")) {
  await $`launchctl bootout gui/${uid}/${label}`.nothrow().quiet();
  await $`rm -rf ${dest} ${agent}`;
  console.log("uninstalled (settings stay in ~/.config/notch-pill)");
  process.exit(0);
}

await $`rm -rf ${app} && mkdir -p ${app}/Contents/MacOS`;
const sources = (await $`ls ${root}/Sources`.text()).trim().split("\n").map((f) => `${root}/Sources/${f}`);
const arch = process.arch === "arm64" ? "arm64" : "x86_64";
await $`swiftc -O -parse-as-library -target ${arch}-apple-macos14.2 -framework AppKit -framework SwiftUI -framework CoreAudio -framework AVFoundation -framework IOBluetooth -framework EventKit -o ${app}/Contents/MacOS/NotchPill ${sources}`;
const plist = (await Bun.file(`${root}/Info.plist`).text()).replace("__BUNDLE_ID__", bundleId).replace("__VERSION__", version);
await Bun.write(`${app}/Contents/Info.plist`, plist);
await $`codesign -f -s ${identity} --options runtime --entitlements ${root}/NotchPill.entitlements ${app}`.quiet();
console.log(`built ${app} (${bundleId}, signed ${identity === "-" ? "ad-hoc" : identity})`);

if (process.argv.includes("--install")) {
  await $`mkdir -p ${home}/Applications ${home}/Library/LaunchAgents && rm -rf ${dest} && ditto ${app} ${dest}`;
  await Bun.write(agent, `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${label}</string>
<key>ProgramArguments</key><array><string>${dest}/Contents/MacOS/NotchPill</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ProcessType</key><string>Interactive</string>
<key>StandardErrorPath</key><string>${home}/Library/Logs/notch-pill.log</string>
</dict></plist>
`);
  // bootout + bootstrap (not kickstart) so a changed plist is actually reloaded.
  await $`launchctl bootout gui/${uid}/${label}`.nothrow().quiet();
  await Bun.sleep(500);
  await $`launchctl bootstrap gui/${uid} ${agent}`;
  console.log(`installed ${dest}; starts at login. Log: ~/Library/Logs/notch-pill.log`);
}
