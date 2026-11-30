// Desktop To-Do — KatiKati's To-Do box, rebuilt for Wijeti.
//
// Items persist in this widget's own localStorage entry, so they survive refreshes and relaunches.
// Click a row to tick it off; the × removes it.

export const refreshFrequency = 60000;

const KEY = "wijeti.katikati.todo.v1";

const load = () => {
  try {
    const parsed = JSON.parse(localStorage.getItem(KEY) || "[]");
    return Array.isArray(parsed) ? parsed : [];
  } catch (error) {
    return [];
  }
};

const persist = (items) => {
  try {
    localStorage.setItem(KEY, JSON.stringify(items));
  } catch (error) {
    /* Storage can be unavailable; the list still works for this session. */
  }
};

export const initialState = { items: load(), draft: "" };

export const updateState = (event, previous) => {
  const state = previous || { items: [], draft: "" };
  switch (event && event.type) {
    case "DRAFT":
      return { ...state, draft: event.text };
    case "ADD": {
      const text = (state.draft || "").trim();
      if (!text) return state;
      const next = {
        items: [...state.items, { id: Date.now(), text, done: false }],
        draft: "",
      };
      persist(next.items);
      return next;
    }
    case "TOGGLE": {
      const next = {
        ...state,
        items: state.items.map((item) =>
          item.id === event.id ? { ...item, done: !item.done } : item
        ),
      };
      persist(next.items);
      return next;
    }
    case "REMOVE": {
      const next = { ...state, items: state.items.filter((item) => item.id !== event.id) };
      persist(next.items);
      return next;
    }
    default:
      return state;
  }
};

export const className = `
  position: fixed;
  right: 24px;
  top: 152px;
  width: 268px;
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

  .count {
    font-size: 11px;
    opacity: 0.5;
    font-variant-numeric: tabular-nums;
  }

  .empty {
    font-size: 12px;
    opacity: 0.45;
    padding: 6px 0 10px;
  }

  .item {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 5px 0;
    border-top: 1px solid rgba(255, 255, 255, 0.07);
  }

  .item:first-of-type {
    border-top: 0;
  }

  .check {
    width: 15px;
    height: 15px;
    flex: none;
    border-radius: 50%;
    border: 1.5px solid rgba(255, 255, 255, 0.35);
    display: flex;
    align-items: center;
    justify-content: center;
    font-size: 9px;
    cursor: pointer;
  }

  .check.done {
    background: hsl(145, 60%, 48%);
    border-color: hsl(145, 60%, 48%);
    color: #08240f;
  }

  .text {
    flex: 1;
    line-height: 1.35;
    word-break: break-word;
    cursor: pointer;
  }

  .text.done {
    opacity: 0.4;
    text-decoration: line-through;
  }

  .remove {
    flex: none;
    opacity: 0.25;
    cursor: pointer;
    font-size: 13px;
    padding: 0 2px;
  }

  .remove:hover {
    opacity: 0.8;
  }

  .add {
    display: flex;
    gap: 6px;
    margin-top: 10px;
    padding-top: 10px;
    border-top: 1px solid rgba(255, 255, 255, 0.1);
  }

  input {
    flex: 1;
    min-width: 0;
    background: rgba(255, 255, 255, 0.08);
    border: 1px solid rgba(255, 255, 255, 0.12);
    border-radius: 7px;
    padding: 5px 8px;
    color: inherit;
    font: inherit;
    font-size: 12px;
    outline: none;
  }

  input::placeholder {
    color: rgba(255, 255, 255, 0.3);
  }

  button {
    flex: none;
    background: rgba(255, 255, 255, 0.14);
    border: 0;
    border-radius: 7px;
    color: inherit;
    font: inherit;
    font-size: 12px;
    padding: 5px 10px;
    cursor: pointer;
  }
`;

export const render = ({ items = [], draft = "" }, dispatch) => {
  const remaining = items.filter((item) => !item.done).length;
  return (
    <div>
      <div className="head">
        <span className="title">To-Do</span>
        <span className="count">{items.length === 0 ? "" : `${remaining} left`}</span>
      </div>
      {items.length === 0 ? (
        <div className="empty">Nothing yet. Add the first thing below.</div>
      ) : (
        items.map((item) => (
          <div className="item" key={item.id}>
            <span
              className={item.done ? "check done" : "check"}
              onClick={() => dispatch({ type: "TOGGLE", id: item.id })}
            >
              {item.done ? "✓" : ""}
            </span>
            <span
              className={item.done ? "text done" : "text"}
              onClick={() => dispatch({ type: "TOGGLE", id: item.id })}
            >
              {item.text}
            </span>
            <span className="remove" onClick={() => dispatch({ type: "REMOVE", id: item.id })}>
              ×
            </span>
          </div>
        ))
      )}
      <div className="add">
        <input
          value={draft}
          placeholder="Add a task…"
          onChange={(event) => dispatch({ type: "DRAFT", text: event.target.value })}
          onKeyDown={(event) => {
            if (event.key === "Enter") dispatch({ type: "ADD" });
          }}
        />
        <button onClick={() => dispatch({ type: "ADD" })}>Add</button>
      </div>
    </div>
  );
};
