// Year Progress — KatiKati's year box, rebuilt for Wijeti. No network: day-of-year arithmetic only.

export const command = `date "+%j|%Y|%H|%M"`;
export const refreshFrequency = 60000;

export const className = `
  position: fixed;
  left: 50%;
  top: 24px;
  transform: translateX(-50%);
  width: 300px;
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

  .year {
    font-size: 11px;
    opacity: 0.45;
    font-variant-numeric: tabular-nums;
  }

  .big {
    font-size: 38px;
    font-weight: 200;
    line-height: 1;
    font-variant-numeric: tabular-nums;
    margin-bottom: 12px;
  }

  .big small {
    font-size: 17px;
    opacity: 0.5;
    margin-left: 2px;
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
    background: linear-gradient(90deg, hsl(205, 80%, 58%), hsl(265, 70%, 66%));
  }

  .note {
    margin-top: 8px;
    font-size: 11px;
    opacity: 0.5;
    display: flex;
    justify-content: space-between;
  }
`;

export const render = ({ output }) => {
  const parts = (output || "").trim().split("|");
  const dayOfYear = Number(parts[0]) || 1;
  const year = parts[1] || String(new Date().getFullYear());
  const isLeap = (Number(year) % 4 === 0 && Number(year) % 100 !== 0) || Number(year) % 400 === 0;
  const total = isLeap ? 366 : 365;
  const percent = Math.max(0, Math.min(100, (dayOfYear / total) * 100));
  const left = Math.max(0, total - dayOfYear);
  return (
    <div>
      <div className="head">
        <span className="title">Year Progress</span>
        <span className="year">{year} · day {dayOfYear}</span>
      </div>
      <div className="big">
        {percent.toFixed(1)}
        <small>%</small>
      </div>
      <div className="track">
        <div className="fill" style={{ width: `${percent.toFixed(2)}%` }} />
      </div>
      <div className="note">
        <span>{dayOfYear} of {total} days</span>
        <span>{left} days left</span>
      </div>
    </div>
  );
};
