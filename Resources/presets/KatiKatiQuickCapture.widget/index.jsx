// Quick Capture — KatiKati's scratch box, rebuilt for Wijeti.
//
// Whatever you type is written to this widget's localStorage entry on every keystroke, so closing
// the lid or relaunching Wijeti does not lose it.

export const refreshFrequency = 60000;

const KEY = "wijeti.katikati.quickCapture.v1";

const load = () => {
  try {
    return localStorage.getItem(KEY) || "";
  } catch (error) {
    return "";
  }
};

const persist = (text) => {
  try {
    localStorage.setItem(KEY, text);
  } catch (error) {
    /* Storage can be unavailable; the note still works for this session. */
  }
};

export const initialState = { text: load() };

export const updateState = (event, previous) => {
  const state = previous || { text: "" };
  if (event && event.type === "TYPE") {
    persist(event.text);
    return { text: event.text };
  }
  if (event && event.type === "CLEAR") {
    persist("");
    return { text: "" };
  }
  return state;
};

export const className = `
  position: fixed;
  left: 24px;
  /* Below the Word of the Day card (bottom: 32%), which shares this edge. At 60% the two
     overlapped on a 1112 pt display; 72% clears it and still scales with the screen. */
  top: 72%;
  width: 290px;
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
    margin-bottom: 8px;
  }

  .title {
    font-size: 12px;
    font-weight: 600;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    opacity: 0.65;
  }

  .clear {
    font-size: 11px;
    opacity: 0.4;
    cursor: pointer;
  }

  .clear:hover {
    opacity: 0.9;
  }

  textarea {
    width: 100%;
    height: 120px;
    box-sizing: border-box;
    resize: none;
    background: rgba(255, 255, 255, 0.06);
    border: 1px solid rgba(255, 255, 255, 0.1);
    border-radius: 10px;
    padding: 9px 10px;
    color: inherit;
    font: inherit;
    font-size: 12px;
    line-height: 1.45;
    outline: none;
  }

  textarea::placeholder {
    color: rgba(255, 255, 255, 0.3);
  }

  .foot {
    margin-top: 7px;
    font-size: 10px;
    opacity: 0.4;
    text-align: right;
  }
`;

export const render = ({ text = "" }, dispatch) => (
  <div>
    <div className="head">
      <span className="title">Quick Capture</span>
      <span className="clear" onClick={() => dispatch({ type: "CLEAR" })}>
        clear
      </span>
    </div>
    <textarea
      value={text}
      placeholder="Park a thought here…"
      onChange={(event) => dispatch({ type: "TYPE", text: event.target.value })}
    />
    <div className="foot">{text.length === 0 ? "saved locally" : `${text.length} characters · saved`}</div>
  </div>
);
