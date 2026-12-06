import "./choice-answer.css";

type ChoiceAnswerProps = {
  kind: "single_choice" | "multiple_choice";
  options: readonly { label: string; text: string }[];
  selectedOptions: readonly string[];
};

export default function ChoiceAnswer({ kind, options, selectedOptions }: ChoiceAnswerProps) {
  const correct = new Set(selectedOptions);
  const answerLabels = options.filter(({ label }) => correct.has(label)).map(({ label }) => label);

  return (
    <div className="choice-answer">
      <div className="choice-answer__overview">
        <span className="choice-answer__kind">{kind === "single_choice" ? "单选题" : "多选题"}</span>
        {answerLabels.length > 0 && (
          <strong className="choice-answer__correct">正确答案 {answerLabels.join("、")}</strong>
        )}
      </div>
      <ul className="choice-answer__options" aria-label="选项" role="list">
        {options.map(({ label, text }) => {
          const isCorrect = correct.has(label);
          return (
            <li key={label} className="choice-answer__option" data-correct={isCorrect}>
              <strong className="choice-answer__letter">{label}</strong>
              <div className="choice-answer__body">
                <span className="choice-answer__text">{text}</span>
                {isCorrect && <span className="choice-answer__mark">正确</span>}
              </div>
            </li>
          );
        })}
      </ul>
    </div>
  );
}
