#!/usr/bin/env bun
/**
 * Table-driven tests for the catalog categorizer.
 *
 * Three tables, because the ordering is the risky part:
 *  - FIXED: widgets that were filed under "Other" and now have an obvious home.
 *  - KEPT:  widgets that must not move; a new keyword that grabs one of these is a regression.
 *  - OTHER: widgets with no defensible home in the nine categories, so a new rule must not
 *           quietly claim them either.
 *
 *   bun Scripts/test-categorizer.mjs
 */
import assert from 'node:assert/strict';
import { classify } from './lib/categorize.mjs';

const FIXED = [
  ['Luminous Time', 'An animated gradient background, time widget', '', 'Clock & Calendar'],
  ['remainig days', "The approx. days you'll live", '', 'Clock & Calendar'],
  ['Oratio', 'A tabbed desktop widget displaying three classic Catholic prayers: Reg…', '', 'Minimal & Quotes'],
  ['一醒', '方寸一句 · 豁然一醒 - 一款优雅的桌面名言显示插件', '', 'Minimal & Quotes'],
  ['11th Commandment', 'a cypher for your desktop', '', 'Minimal & Quotes'],
  ['Ubersicht Terminal Widget', '', '#{userc};#{datec};#{hostc}', 'Developer & Git'],
  ['stockx.widget', '', '/usr/local/bin/node stockx.widget/src/scrape.js', 'Finance & Crypto'],
  ['Vintage Apple', 'Some happy, vintage flair for your modern Mac.', 'system_profiler SPHardwareDataType', 'System & Telemetry'],
  ['SDCardLocation', 'Ubersicht widget to visually see where the SD card slot is on an iMac', '', 'System & Telemetry'],
  ['Ubersicht current key layout', 'Shows current keymap as a flag', '', 'System & Telemetry'],
  ['Oura chart', 'Chart with the last 15 days of your sleep / deep sleep / readiness', '', 'System & Telemetry'],
  ['OpenHAB3', "This is a small widget für 'Übersicht' where you can have an overview", "curl -sS -f -u '#{api_token}:'", 'System & Telemetry'],
  ['Layout Controller', 'Move Übersicht widgets around the desktop like windows', '', 'System & Telemetry'],
  ['Position', 'Control the placement of other widgets.', '', 'System & Telemetry'],
  ['Margins', 'Keeps widgets from getting covered up by the Dock or desktop icons.', '', 'System & Telemetry'],
  ['Theme Controller', 'Invisible widget that publishes theme CSS variables', 'theme-controller.widget/lib/darkness.sh', 'System & Telemetry'],
  ['NightShades', "This widget alows to quickly apply a dark overlay or 'Shades' to the w…", '', 'System & Telemetry'],
  ['MiniBar', 'Yet another bar widget.', '', 'System & Telemetry'],
  ['Vertical Bar', 'A responsive AeroSpace status bar with workspaces, active windows per…', '', 'System & Telemetry'],
  ['Division Order Calculator', '4-tab oil & gas calculator for Division Orders', '', 'Productivity & Tasks'],
  ['daily-ai-prompt', 'One daily AI prompt on a frosted-glass panel; click to copy', '', 'Productivity & Tasks'],
  ['craigslist', 'An Übersicht widget for pulling in a Craigslist seach.', '', 'Productivity & Tasks'],
  ['Thundergun', 'Real-time typing speed monitor. Displays RAW (1-min rolling average)', '', 'Productivity & Tasks'],
  ['How Many People Are In Space Right Now?', 'Shows the number of people (including names) that are in space right now', 'curl -s "http://api.open-notify.org/astros.json"', 'Weather'],
];

const KEPT = [
  ['Word of the Day', 'A word and its definition', 'date', 'Minimal & Quotes'],
  ['Quote of the Day', 'A daily quote', 'date', 'Minimal & Quotes'],
  ['World Clock', 'Clocks around the world', '', 'Clock & Calendar'],
  ['Pomodoro', 'Focus timer', '', 'Clock & Calendar'],
  ['Weather Radar', 'Rain radar map', '', 'Weather'],
  ['Air Quality', 'AQI readout', '', 'Weather'],
  ['Bitcoin Ticker', 'Live BTC price', 'curl https://api.example.com/btc', 'Finance & Crypto'],
  ['GitHub Contributions', 'Contribution graph', 'git log', 'Developer & Git'],
  ['Network Speed Test', 'Download and upload speed', 'curl https://example.com', 'Network & IP'],
  ['System Status', 'CPU and memory', 'top -l 1', 'System & Telemetry'],
  ['Disk Usage', 'Free space per volume', 'df -h', 'System & Telemetry'],
  ['Battery', 'Charge level', 'pmset -g batt', 'System & Telemetry'],
  ['Todoist Tasks', 'Your tasks for today', '', 'Productivity & Tasks'],
  ['Strava', 'Weekly distance', '', 'Productivity & Tasks'],
  ['Spotify Current Track', 'Now playing', '', 'Now Playing & Media'],
  ['Terminal', 'A shell in a widget', 'zsh -c ls', 'Developer & Git'],
];

const OTHER = [
  ['gradient-bg', 'A color-changing gradient background for Übersicht', ''],
  ['animated-wallpaper', 'A full-screen live WebGL shader wallpaper', ''],
  ['wallpaper-switcher', 'Browse and set your desktop wallpaper from ~/Pictures/Wallpapers.', ''],
  ['potd', 'Display a new wallpaper from various internet picture-of-the-day sources', ''],
  ['Solar System', '', ''],
  ['Three-Body Simulation', 'Real-time three-body gravitational simulation', ''],
  ['rotating-3d-model', 'A live, auto-rotating 3D PBR model that changes daily', ''],
  ['yinyang-lavalamp', 'floating 3d css-only yinyang animation', ''],
  ['Happy Mothersday with Kaya 2023', 'A short pixelart of my mother an dog', ''],
  ['Profile', 'A nice way to see your profile picture right in the middle of your desktop', 'id -F'],
  ['Twitter Profile', 'displays the twitter profile picture', ''],
  ['reddit-karma', 'adds up your post and comment karma', 'python ./reddit-karma.widget/script.py'],
  ['adjustable social media icons', 'add your favourite social media links to your desktop', 'whoami'],
  ['League of Legends Current Game', 'Shows your current LoL game.', ''],
  ['Live Tennis', 'Live tennis on your desktop: matches in play with set score', ''],
  ['worldcup', "Display today's worldcup matches", ''],
  ['nextGame/currentGame-NHL.widget', 'Widget displaying the next/current game information', ''],
  ['Useful Information Display', 'This widget displays useful information on the desktop', ''],
  ['Widgets', '', ''],
  ['home', 'Home is a themeable block-style widget for Übersicht', ''],
];

let failures = 0;
const check = (table, name, description, command, expected, kind) => {
  const actual = classify(name, description, command);
  if (actual !== expected) {
    failures += 1;
    console.error(`✗ [${kind}] ${JSON.stringify(name)} → ${actual} (expected ${expected})`);
  }
};

for (const [name, description, command, expected] of FIXED) check(FIXED, name, description, command, expected, 'fixed');
for (const [name, description, command, expected] of KEPT) check(KEPT, name, description, command, expected, 'kept');
for (const [name, description, command] of OTHER) check(OTHER, name, description, command, 'Other', 'other');

const total = FIXED.length + KEPT.length + OTHER.length;
if (failures) {
  console.error(`\n${failures} of ${total} categorizer cases failed`);
  process.exit(1);
}
console.log(`categorizer: ${total} cases pass (${FIXED.length} fixed, ${KEPT.length} kept, ${OTHER.length} still Other)`);
