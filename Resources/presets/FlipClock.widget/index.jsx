// Flip Clock — a split-flap HH:MM with the date underneath.
// Wijeti draws this preset natively; this page is the fallback for a layer that also holds an
// imported widget, so it matches the card without depending on a shell command.

export const command = ``;
export const refreshFrequency = 1000;

const pad = (value) => String(value).padStart(2, "0");

const timeParts = () => {
  const now = new Date();
  const hour = pad(now.getHours());
  const minute = pad(now.getMinutes());
  const date = now
    .toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" })
    .toUpperCase();
  return { hour, minute, date };
};

export const className = `
  position: fixed;
  top: 24px;
  left: 24px;
  width: 260px;
  box-sizing: border-box;
  padding: 16px 18px;
  background: #121214;
  border: 1px solid rgba(232, 227, 217, 0.18);
  border-radius: 16px;
  color: #f4f1ea;
  font-family: -apple-system, "SF Mono", "Helvetica Neue";
  font-variant-numeric: tabular-nums;

  .row { display: flex; align-items: center; gap: 6px; }

  .tile {
    width: 70px;
    height: 52px;
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 32px;
    font-weight: 600;
    background: rgba(255, 255, 255, 0.07);
    border: 1px solid rgba(232, 227, 217, 0.18);
    border-radius: 8px;
    position: relative;
  }

  .tile::after {
    content: "";
    position: absolute;
    left: 0;
    right: 0;
    top: 50%;
    height: 1px;
    background: rgba(0, 0, 0, 0.45);
  }

  .colon { opacity: 0.6; font-size: 26px; font-weight: 600; }

  .date {
    margin-top: 9px;
    font-size: 11px;
    font-weight: 500;
    letter-spacing: 0.06em;
    color: #e8e3d9;
    opacity: 0.8;
  }
`;

export const render = () => {
  const { hour, minute, date } = timeParts();
  return (
    <div>
      <div className="row">
        <div className="tile">{hour}</div>
        <div className="colon">:</div>
        <div className="tile">{minute}</div>
      </div>
      <div className="date">{date}</div>
    </div>
  );
};
