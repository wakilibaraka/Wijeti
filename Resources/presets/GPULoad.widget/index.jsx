// GPU Load — utilization from the graphics driver, or an explicit unavailable state.
// The native card reads IOKit directly; this fallback asks the same driver through ioreg, so a
// layer that also holds an imported widget still shows the same number instead of a blank card.

export const command = `ioreg -r -d 1 -c IOAccelerator | awk '/Device Utilization %/ {print $NF; exit}'`;

export const refreshFrequency = 2000;

export const className = `
  position: fixed;
  top: 24px;
  left: 24px;
  width: 240px;
  box-sizing: border-box;
  padding: 14px 16px;
  background: rgba(13, 10, 24, 0.78);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(167, 139, 250, 0.22);
  border-radius: 20px;
  color: #f4f1ff;
  font-family: -apple-system, "Helvetica Neue";
  font-variant-numeric: tabular-nums;

  .head {
    font-size: 9px;
    font-weight: 600;
    letter-spacing: 0.08em;
    opacity: 0.55;
    margin-bottom: 8px;
  }

  .value {
    font-size: 34px;
    font-weight: 600;
    color: #a78bfa;
  }

  .caption {
    margin-top: 6px;
    font-size: 9.5px;
    opacity: 0.65;
  }
`;

export const render = ({ output }) => {
  const digits = String(output || "").replace(/[^0-9]/g, "");
  const utilization = digits === "" ? null : Number(digits);

  return (
    <div>
      <div className="head">GPU</div>
      <div className="value">{utilization === null ? "—" : `${Math.min(utilization, 100)}%`}</div>
      <div className="caption">
        {utilization === null ? "Unavailable on this Mac" : "GPU utilization"}
      </div>
    </div>
  );
};
