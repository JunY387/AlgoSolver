import "./pairing-keypad.css";

type PairingKeypadProps = {
  code: string;
  onChange: (code: string) => void;
  disabled: boolean;
};

export default function PairingKeypad({ code, onChange, disabled }: PairingKeypadProps) {
  const digitsDisabled = disabled || code.length >= 6;
  const editDisabled = disabled || !code;

  function digitKey(digit: string) {
    return (
      <button key={digit} type="button" className="button secondary" disabled={digitsDisabled}
        onClick={() => onChange(code + digit)}>
        {digit}
      </button>
    );
  }

  return (
    <div className="pairing-keypad" role="group" aria-label="配对码数字键盘">
      {Array.from("123456789", digitKey)}
      <button type="button" className="button quiet" disabled={editDisabled} onClick={() => onChange("")}>清空</button>
      {digitKey("0")}
      <button type="button" className="button quiet" disabled={editDisabled} onClick={() => onChange(code.slice(0, -1))}>退格</button>
    </div>
  );
}
