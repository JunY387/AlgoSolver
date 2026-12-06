import { Minus, Plus } from "lucide-react";
import "./camera-zoom.css";

type CameraZoomProps = {
  value: number;
  minimum?: number;
  maximum: number;
  step?: number;
  disabled?: boolean;
  onChange: (value: number) => void;
};

const multiplierFormat = new Intl.NumberFormat("zh-CN", { maximumFractionDigits: 2 });

export default function CameraZoom({ value, minimum = 1, maximum, step = .5, disabled, onChange }: CameraZoomProps) {
  const larger = Math.min(value + step, maximum);
  const smaller = Math.max(value - step, minimum);

  return (
    <div className="camera-zoom" role="group" aria-label="摄像头变焦">
      <button type="button" aria-label="缩小画面" disabled={disabled || value - smaller < .000001}
        onClick={() => onChange(smaller)}>
        <Minus size={20} aria-hidden="true" />
      </button>
      <output className="camera-zoom-value" aria-label="当前变焦倍率">{multiplierFormat.format(value)}×</output>
      <button type="button" aria-label="放大画面" disabled={disabled || larger - value < .000001}
        onClick={() => onChange(larger)}>
        <Plus size={20} aria-hidden="true" />
      </button>
    </div>
  );
}
