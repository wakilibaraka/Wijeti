// System Telemetry — RAM, CPU, storage, network and thermal pressure in one readout.
// The native card reads these through the host; this fallback uses the same commands, so a layer
// that also holds an imported widget still shows the same numbers.

export const command = `
vm=$(vm_stat)
page=$(sysctl -n hw.pagesize)
active=$(echo "$vm" | awk '/Pages active/ {gsub(/\\./,"",$3); print $3}')
wired=$(echo "$vm" | awk '/Pages wired/ {gsub(/\\./,"",$4); print $4}')
compressed=$(echo "$vm" | awk '/Pages occupied by compressor/ {gsub(/\\./,"",$5); print $5}')
total=$(sysctl -n hw.memsize)
used=$(( (active + wired + compressed) * page ))
ram=$(( used * 100 / total ))
cpu=$(ps -A -o %cpu | awk '{s+=$1} END {print int(s)}')
disk=$(df -k / | awk 'NR==2 {printf "%d %d %d", $3*100/($3+$4), $4/1024/1024, ($3+$4)/1024/1024}')
net=""
thermal=$(pmset -g therm | awk '/CPU_Speed_Limit/ {print $3}')
echo "$ram|$cpu|$disk|$thermal"
`;

export const refreshFrequency = 2000;

export const className = `
  position: fixed;
  top: 24px;
  left: 24px;
  width: 280px;
  box-sizing: border-box;
  padding: 14px 16px;
  background: rgba(10, 20, 22, 0.78);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(98, 214, 196, 0.22);
  border-radius: 18px;
  color: #f2f7f6;
  font-family: -apple-system, "Helvetica Neue";
  font-size: 11px;
  font-variant-numeric: tabular-nums;

  .head {
    font-size: 9px;
    font-weight: 600;
    letter-spacing: 0.08em;
    opacity: 0.55;
    margin-bottom: 8px;
  }

  .row {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    margin-bottom: 5px;
  }

  .label { opacity: 0.6; }
  .value { font-weight: 600; color: #62d6c4; }
  .value.warn { color: #f9ad47; }
  .value.crit { color: #f55c57; }

  .track {
    height: 3px;
    border-radius: 2px;
    background: rgba(255, 255, 255, 0.14);
    overflow: hidden;
    margin-bottom: 9px;
  }

  .fill { height: 100%; background: #62d6c4; }

  .foot {
    display: flex;
    justify-content: space-between;
    padding-top: 7px;
    border-top: 1px solid rgba(98, 214, 196, 0.16);
    opacity: 0.75;
  }
`;

const level = (fraction) => (fraction >= 0.95 ? "crit" : fraction >= 0.85 ? "warn" : "");

export const render = ({ output }) => {
  const [ramRaw, cpuRaw, diskRaw, thermalRaw] = (output || "").trim().split("|");
  const ram = Number(ramRaw) || 0;
  const cpu = Number(cpuRaw) || 0;
  const [used, free, total] = (diskRaw || "").split(" ").map(Number);
  const freeFraction = total > 0 ? free / total : 1;
  const diskLevel = freeFraction <= 0.05 ? "crit" : freeFraction <= 0.1 ? "warn" : "";
  const thermal = thermalRaw === "" || thermalRaw === undefined ? "Nominal" : `${thermalRaw}% perf`;

  return (
    <div>
      <div className="head">SYSTEM</div>
      <div className="row">
        <span className="label">RAM</span>
        <span className={`value ${level(ram / 100)}`}>{ram}%</span>
      </div>
      <div className="track">
        <div className="fill" style={{ width: `${Math.min(ram, 100)}%` }} />
      </div>
      <div className="row">
        <span className="label">CPU</span>
        <span className="value">{cpu}%</span>
      </div>
      <div className="row">
        <span className="label">SSD</span>
        <span className={`value ${diskLevel}`}>{free} GB free</span>
      </div>
      <div className="track">
        <div className="fill" style={{ width: `${Math.min(used || 0, 100)}%` }} />
      </div>
      <div className="foot">
        <span>Thermal</span>
        <span>{thermal}</span>
      </div>
    </div>
  );
};
