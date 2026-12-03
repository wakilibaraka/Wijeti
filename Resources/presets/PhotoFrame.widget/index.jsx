// Photo Frame — a picture or a folder slideshow, edge to edge in a rounded frame.
// Wijeti draws this preset natively, where it can read the chosen file without a permissions
// prompt; this fallback explains the frame when an imported widget shares the layer.

export const command = `echo "$HOME/Pictures"`;
export const refreshFrequency = 30000;

export const className = `
  position: fixed;
  top: 24px;
  left: 24px;
  width: 320px;
  height: 220px;
  box-sizing: border-box;
  overflow: hidden;
  border-radius: 22px;
  border: 1px solid rgba(201, 162, 126, 0.22);
  background:
    radial-gradient(120% 90% at 30% 20%, rgba(201, 162, 126, 0.35), transparent 60%),
    linear-gradient(160deg, #1b1b1f, #0b0b0d);
  color: rgba(255, 255, 255, 0.86);
  font-family: -apple-system, "Helvetica Neue";
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;

  .glyph { font-size: 26px; opacity: 0.5; }
  .title { font-size: 12px; font-weight: 600; letter-spacing: 0.01em; }
  .hint { font-size: 10px; opacity: 0.5; max-width: 240px; text-align: center; line-height: 1.4; }
  .caption {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    padding: 18px 12px 9px;
    font-size: 10px;
    background: linear-gradient(to bottom, transparent, rgba(0, 0, 0, 0.55));
  }
`;

export const render = ({ output }) => {
  const folder = (output || "").trim();
  return (
    <div>
      <div className="glyph">◫</div>
      <div className="title">Photo Frame</div>
      <div className="hint">
        Wijeti shows this frame natively. Pick a photo or folder in the inspector to fill it.
      </div>
      {folder ? <div className="caption">{folder}</div> : null}
    </div>
  );
};
