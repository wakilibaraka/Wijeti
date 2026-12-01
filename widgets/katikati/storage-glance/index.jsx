// Storage Glance — KatiKati's disk box, rebuilt for Wijeti. Reads the root volume with df, so it
// needs no refresh of its own beyond the command schedule.

export const command = `df -k / | awk 'NR==2 {print $2"|"$3"|"$4}'`;
export const refreshFrequency = 120000;

export const className = `
  position: fixed;
  right: 24px;
  bottom: 168px;
  width: 250px;
  box-sizing: border-box;
  padding: 14px 16px;
  background: rgba(18, 18, 22, 0.62);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(255, 255, 255, 0.14);
  border-radius: 18px;
  color: #f5f5f7;
  font-family: -apple-system, 'Helvetica Neue';
  font-size: 13px;

  .head {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    margin-bottom: 10px;
  }

  .title {
    font-size: 12px;
    font-weight: 600;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    opacity: 0.65;
  }

  .free {
    font-size: 11px;
    opacity: 0.5;
    font-variant-numeric: tabular-nums;
  }

  .amount {
    font-size: 28px;
    font-weight: 200;
    line-height: 1;
    font-variant-numeric: tabular-nums;
    margin-bottom: 4px;
  }

  .amount small {
    font-size: 13px;
    opacity: 0.5;
    margin-left: 3px;
  }

  .sub {
    font-size: 11px;
    opacity: 0.5;
    margin-bottom: 10px;
    font-variant-numeric: tabular-nums;
  }

  .track {
    height: 6px;
    background: rgba(255, 255, 255, 0.16);
    border-radius: 3px;
    overflow: hidden;
  }

  .fill {
    height: 100%;
    border-radius: 3px;
    background: hsl(4, 72%, 58%);
  }

  .fill.warn {
    background: hsl(32, 82%, 58%);
  }
`;

const gb = (kilobytes) => (kilobytes / 1024 / 1024).toFixed(0);

export const render = ({ output }) => {
  const parts = (output || "").trim().split("|").map(Number);
  const total = parts[0];
  const used = parts[1];
  if (!total || !used) {
    return (
      <div>
        <div className="head">
          <span className="title">Storage</span>
        </div>
        <div className="sub">df did not answer; the next refresh tries again.</div>
      </div>
    );
  }
  const percent = Math.max(0, Math.min(100, (used / total) * 100));
  return (
    <div>
      <div className="head">
        <span className="title">Storage</span>
        <span className="free">{gb(total - used)} GB free</span>
      </div>
      <div className="amount">
        {percent.toFixed(0)}
        <small>% used</small>
      </div>
      <div className="sub">
        {gb(used)} GB of {gb(total)} GB
      </div>
      <div className="track">
        <div
          className={percent >= 85 ? "fill warn" : "fill"}
          style={{ width: `${percent.toFixed(1)}%` }}
        />
      </div>
    </div>
  );
};
