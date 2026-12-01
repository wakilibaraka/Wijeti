// Word of the Day — KatiKati's word box, rebuilt for Wijeti. The list ships offline, so the word
// changes at midnight without a request.

export const command = `date "+%j"`;
export const refreshFrequency = 60000;

const words = [
  ["petrichor", "noun", "The smell of earth after rain."],
  ["sonder", "noun", "The awareness that every passer-by has a life as vivid as your own."],
  ["liminal", "adjective", "Occupying a threshold between two states."],
  ["halcyon", "adjective", "Calm, peaceful, and untroubled; idyllic."],
  ["obfuscate", "verb", "To make unclear or hard to understand."],
  ["aplomb", "noun", "Self-confidence in a demanding situation."],
  ["lacuna", "noun", "A gap or missing part, especially in a manuscript."],
  ["susurrus", "noun", "A whispering or rustling sound."],
  ["ephemeral", "adjective", "Lasting for a very short time."],
  ["gossamer", "noun", "Something light, thin, and delicate."],
  ["mellifluous", "adjective", "Sweet or musical; pleasant to hear."],
  ["quixotic", "adjective", "Idealistic and impractical."],
  ["repose", "noun", "A state of restfulness or tranquillity."],
  ["tessellate", "verb", "To arrange shapes so they fit together without gaps."],
  ["umbra", "noun", "The fully shaded inner region of a shadow."],
  ["verdant", "adjective", "Green with grass or foliage."],
  ["wanderlust", "noun", "A strong desire to travel."],
  ["zephyr", "noun", "A soft, gentle breeze."],
  ["candor", "noun", "The quality of being open and honest."],
  ["dovetail", "verb", "To fit together harmoniously."],
  ["eloquent", "adjective", "Fluent and persuasive in speech or writing."],
  ["frisson", "noun", "A sudden thrill of excitement."],
  ["gestalt", "noun", "A whole that is more than the sum of its parts."],
  ["harbinger", "noun", "A sign of something to come."],
  ["ineffable", "adjective", "Too great to be expressed in words."],
  ["juxtapose", "verb", "To place things side by side for contrast."],
  ["kindle", "verb", "To arouse or inspire an emotion."],
  ["lucid", "adjective", "Clear and easy to understand."],
  ["munificent", "adjective", "Very generous."],
  ["nuance", "noun", "A subtle difference in meaning or tone."],
  ["opulent", "adjective", "Luxurious and wealthy."],
  ["pellucid", "adjective", "Translucently clear."],
  ["quell", "verb", "To put an end to; suppress."],
  ["resilient", "adjective", "Able to recover quickly from difficulty."],
  ["serendipity", "noun", "A happy accident found while looking for something else."],
  ["tacit", "adjective", "Understood without being stated."],
  ["ubiquitous", "adjective", "Present everywhere at once."],
  ["venerable", "adjective", "Accorded great respect because of age or wisdom."],
  ["wistful", "adjective", "Full of longing or gentle sadness."],
  ["zealous", "adjective", "Showing great energy for a cause."],
];

export const className = `
  position: fixed;
  left: 24px;
  bottom: 32%;
  width: 306px;
  box-sizing: border-box;
  padding: 16px 18px;
  background: rgba(24, 20, 30, 0.66);
  -webkit-backdrop-filter: blur(24px);
  border: 1px solid rgba(255, 255, 255, 0.14);
  border-radius: 18px;
  color: #f5f5f7;
  font-family: -apple-system, 'Helvetica Neue';

  .eyebrow {
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.1em;
    text-transform: uppercase;
    opacity: 0.5;
    margin-bottom: 10px;
  }

  .word {
    font-size: 26px;
    font-weight: 300;
    letter-spacing: -0.01em;
    line-height: 1.1;
  }

  .kind {
    font-size: 11px;
    font-style: italic;
    opacity: 0.5;
    margin: 4px 0 10px;
  }

  .definition {
    font-size: 12px;
    line-height: 1.5;
    opacity: 0.8;
  }
`;

export const render = ({ output }) => {
  const day = Math.max(1, Number((output || "").trim()) || 1);
  const [word, kind, definition] = words[(day - 1) % words.length];
  return (
    <div>
      <div className="eyebrow">Word of the Day</div>
      <div className="word">{word}</div>
      <div className="kind">{kind}</div>
      <div className="definition">{definition}</div>
    </div>
  );
};
