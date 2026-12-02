/**
 * The catalog's categorizer, kept in its own module so the ordering can be tested.
 *
 * `classify` is an ordered matching pass and order *is* the precedence:
 *
 *  1. The name, because a name is the strongest signal a widget has. "Word of the Day" runs
 *     `date` to know when to roll over and would otherwise be filed under clocks.
 *  2. What the widget is built on — a name worth trusting second, like a "Theme Controller" that
 *     publishes CSS variables.
 *  3. Name + description + command, in category order. Commands are the weakest signal: a
 *     network call inside a developer widget must not turn it into a network widget.
 *  4. `Other`, which means "no rule can claim this", not "unexamined".
 *
 * Adding a keyword here is how a widget moves category; there is no per-widget override list, so
 * two runs over the same metadata always produce the same catalog.
 */

/** Keys a widget by what it *is*, before any keyword is consulted. */
export const NAME_RULES = [
  ['Minimal & Quotes', /\b(word of|word ?box|quotes?|qotd|saying|prose|poem|mantra|affirmation|cypher|cipher)\b/i],
  ['Minimal & Quotes', /(名言|语录|一句|格言)/],
  ['Finance & Crypto', /\b(bitcoin|crypto|ticker|stockx|stock|ethereum|price|ticker)\b/i],
  // Widgets that manage the desktop itself: placement, appearance, hardware readouts.
  ['System & Telemetry', /\b(theme|layout|position|margins|key ?layout|keymap)\b/i],
  // "Monitor" is a system monitor (CPU/RAM/disk/processes); its description also says
  // "Terminal Homebrew style", which must not make it a developer widget.
  ['System & Telemetry', /^monitor$/i],
  ['Clock & Calendar', /\b(clock|wordclock|watch|calendar|time ?zone|countdown|timer|stopwatch|sundial|(?<!up-)\btime\b|days? left|remaining days)\b/i],
];

/**
 * Rules over "name description command", first match wins.
 *
 * Network used to match any command containing a URL or `api.`, which swallowed most telemetry
 * and developer widgets, so URLs are not part of the rule and it sits after System and Developer.
 */
export const CATEGORY_RULES = [
  ['Clock & Calendar', /\b(clock|clockwork|wordclock|watch|calendar|date|birthdays?|byrthdays?|holidays?|week ?number|weekday|countdown|timer|stopwatch|pomodoro|world ?clock|sundial|diel|time ?zone|time in words|fuzzy ?time|prayer ?times?|azan|namaz|kanji|days? (left|remaining)|life expectancy|days you.?ll live|lifespan)\b/i],
  ['Weather', /\b(weather|forecast|temperature|wttr|meteo|air[- ]?quality|moon|sunrise|sunset|apod|astronom|uv index|climate|earth view|rain|snow|radar|humidity|precip\w*|tide|space station|\biss\b|in space|astronauts?|satellite|solar propagation)\b/i],
  ['Now Playing & Media', /\b(now playing|spotify|itunes|music|song|lyrics|track|rdio|xiami|album|playbox|sound|audio|player|video|youtube|slideshow|photo|movie|anime|ipod|plex|tautulli|podcast|radio|twitch|stream\w*|slide ?show|carousel|lightroom|instagram|tumblr|waifu|comic|xkcd|screensaver|aerial|apple tv|tv shows?|pic[- ]?display)\b/i],
  ['Finance & Crypto', /\b(crypto|bitcoin|\bbtc\b|ethereum|\beth\b|coin|stock|stockx|ticker|price|market|currency|d[oö]viz|exchange rate|portfolio|finance|binance|trading ?view|dividend|revenue|chiffre d'affaires|nanopool|wallet)\b/i],
  ['Developer & Git', /\b(github|gitlab|bitbucket|git\b|commit|pull request|merge request|contributions|jenkins|circleci|\bci\b|build|deploy|docker|brew|npm|stack ?exchange|stack ?overflow|repository|branch|kubernetes|codex|claude|openai|leetcode|vsts|work items|commandlinefu|commands feed|coding\.net|pbs job|macports|sentry|terminal|shell)\b/i],
  ['Network & IP', /\b(network|\bwifi\b|\bssid\b|\bip\b|public ip|ping\w*|throughput|bandwidth|\bvpn\b|\bdns\b|inet\b|tx[- ]speed|connections?|url status|proxy|firewall|hotspot|latency|speed ?test)\b/i],
  ['System & Telemetry', /\b(\bcpu\b|\bram\b|memory|disk|battery|charge|uptime|\bload\b|fan|process|docker|swap|sensor|system status|\bsys\b|iostats|charging|power|thermal|storage|awake|neofetch|\bsmc\b|\bvms?\b|virtual machine|backup|time ?machine|trash|monitoring|icinga|sensu|netdata|longview|statuscake|transmission|server status|instances|outdated|os version|mac ?os version|up-?time|system_profiler|hardware (info|overview|data)|sd ?card|sd slot|keymap|key ?layout|input source|\bsleep\b|readiness|heart rate|smart ?home|home ?assistant|openhab\d*|dark overlay|widget position|layout controller|\bplacement\b|mini ?bar|status bar|menu ?bar)\b/i],
  ['Productivity & Tasks', /\b(todo|to-do|todolist|todo ?list|task|reminders?|events?|\bical\b|things\b|trello|jira|notification|\bmail\b|inbox|gmail|zendesk|schedule|habit|memos?|project|bookmark|news|omni ?focus|wunderlist\w*|anydo|todoist|ticktick|taskpaper|sticky ?notes?|\bnotes?\b|clipboard|recent|downloads|\brss\b|\bfeed\b|rescuetime|strava|wani ?kani|kindle|reading|\bbook\b|markdown|launcher|launch|folder|search ?bar|search web|contacts|productivity|departure|arrival|transit|\bbart\b|\bmuni\b|\bsbb\b|\bmbta\b|trains?|flights?|calculator|typing|\bprompt\b|craigslist|classifieds)\b/i],
  ['Minimal & Quotes', /\b(minimal|text only|bare|simple|clean|mono|typograph|quote|word of the day|saying|qotd|prose|poem|ayah|prayers?|mantra|affirmation|cypher|cipher)\b/i],
  ['Minimal & Quotes', /(名言|语录|一句|格言)/],
];

export const CATEGORY_ORDER = [
  'Clock & Calendar', 'System & Telemetry', 'Weather', 'Now Playing & Media',
  'Network & IP', 'Productivity & Tasks', 'Finance & Crypto', 'Developer & Git',
  'Minimal & Quotes', 'Other',
];

/** The category a widget belongs to, or `Other` when no rule can claim it. */
export function classify(name, description, command) {
  const bare = String(name || '').trim();
  for (const [category, re] of NAME_RULES) if (re.test(bare)) return category;
  const haystack = [name, description, command].filter(Boolean).join(' ');
  for (const [category, re] of CATEGORY_RULES) if (re.test(haystack)) return category;
  return 'Other';
}
