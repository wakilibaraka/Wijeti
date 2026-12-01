// Keep Awake — KatiKati's sleep box, rebuilt for Wijeti. Shows whether anything is holding a
// system or display sleep assertion right now.

export const command = `pmset -g assertions | grep -E "PreventUserIdle(System|Display)Sleep +1" | sed -E "s/ +1$//"`;
export const refreshFrequency = 60000;

export const className = `
  position: fixed;
  right: 24px;
  top: 34%;
  width: 220px;
  box-sizing: border-box;
  padding: 13px 16px;
  background: rgba(18, 18, 22, 0.62);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(255, 255, 255, 0.14);
  border-radius: 16px;
  color: #f5f5f7;
  font-family: -apple-system, 'Helvetica Neue';
  font-size: 13px;

  .title {
    font-size: 12px;
    font-weight: 600;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    opacity: 0.65;
    margin-bottom: 8px;
  }

  .status {
    font-size: 16px;
    font-weight: 400;
    margin-bottom: 4px;
  }

  .detail {
    font-size: 11px;
    opacity: 0.5;
    line-height: 1.4;
  }
`;

export const render = ({ output }) => {
  const holding = (output || "")
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean);
  return (
    <div>
      <div className="title">Keep Awake</div>
      {holding.length > 0 ? (
        <div>
          <div className="status">Awake</div>
          <div className="detail">
            Sleep held by {holding.length} assertion{holding.length === 1 ? "" : "s"}.
          </div>
        </div>
      ) : (
        <div>
          <div className="status">Free to sleep</div>
          <div className="detail">Nothing is holding a sleep assertion.</div>
        </div>
      )}
    </div>
  );
};
