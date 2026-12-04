// Network Speed — live download and upload throughput from the interface counters.
// The native card reads the same counters through the host; this fallback keeps a layer that also
// holds an imported widget honest, and shows a delta rather than a lifetime total.

export const command = `netstat -ib | awk 'NR > 1 && $1 !~ /^lo/ { rx += $7; tx += $10 } END { printf "%d %d", rx, tx }'`;

export const refreshFrequency = 2000;

let previous = null;

const human = (bytesPerSecond) => {
  if (!Number.isFinite(bytesPerSecond) || bytesPerSecond < 0) return "—";
  const units = ["B", "KB", "MB", "GB"];
  let amount = bytesPerSecond;
  let unit = 0;
  while (amount >= 1024 && unit < units.length - 1) {
    amount /= 1024;
    unit += 1;
  }
  const rounded = unit === 0 ? Math.round(amount) : amount.toFixed(1);
  return `${rounded} ${units[unit]}/s`;
};

export const className = `
  position: fixed;
  top: 24px;
  left: 24px;
  width: 240px;
  box-sizing: border-box;
  padding: 12px 15px;
  background: rgba(8, 18, 27, 0.78);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(91, 192, 255, 0.22);
  border-radius: 16px;
  color: #f2f7fb;
  font-family: -apple-system, "Helvetica Neue";
  font-variant-numeric: tabular-nums;

  .head {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 9px;
    font-weight: 600;
    letter-spacing: 0.08em;
    opacity: 0.55;
    margin-bottom: 8px;
  }

  .row {
    display: flex;
    align-items: baseline;
    gap: 7px;
    margin-bottom: 4px;
  }

  .arrow { color: #5bc0ff; font-size: 12px; width: 12px; }
  .value { font-size: 19px; font-weight: 600; }
  .foot { font-size: 9.5px; opacity: 0.6; margin-top: 6px; }
`;

export const render = ({ output }) => {
  const [rxRaw, txRaw] = String(output).trim().split(/\s+/);
  const totals = { down: Number(rxRaw), up: Number(txRaw) };
  const now = Date.now();
  const rates =
    previous && now > previous.at
      ? {
          down: Math.max(0, totals.down - previous.down) / ((now - previous.at) / 1000),
          up: Math.max(0, totals.up - previous.up) / ((now - previous.at) / 1000),
        }
      : null;
  previous = { ...totals, at: now };

  const down = rates ? human(rates.down) : "—";
  const up = rates ? human(rates.up) : "—";
  const caption = rates ? "Download · Upload" : "Measuring…";

  return (
    <div>
      <div class="head">
        <span>NETWORK</span>
        <span>⇅</span>
      </div>
      <div class="row">
        <span class="arrow">↓</span>
        <span class="value">{down}</span>
      </div>
      <div class="row">
        <span class="arrow">↑</span>
        <span class="value">{up}</span>
      </div>
      <div class="foot">{caption}</div>
    </div>
  );
};
