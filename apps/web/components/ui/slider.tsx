import * as React from "react";
import { cn } from "@/lib/utils";

type SliderElementProps = Omit<React.InputHTMLAttributes<HTMLInputElement>, "value" | "defaultValue" | "onChange">;

interface SliderProps extends SliderElementProps {
  value?: number[];
  defaultValue?: number[];
  onValueChange?: (value: number[]) => void;
  onValueCommit?: (value: number[]) => void;
}

export const Slider = React.forwardRef<HTMLInputElement, SliderProps>(
  ({ className, value, defaultValue, onValueChange, onValueCommit, min = 0, max = 100, step = 1, ...props }, ref) => {
    const currentValue = value?.[0] ?? defaultValue?.[0] ?? Number(min);

    const handleChange = (event: React.ChangeEvent<HTMLInputElement>) => {
      onValueChange?.([Number(event.target.value)]);
    };

    const handleCommit = (event: React.MouseEvent<HTMLInputElement> | React.TouchEvent<HTMLInputElement> | React.KeyboardEvent<HTMLInputElement>) => {
      const target = event.currentTarget;
      onValueCommit?.([Number(target.value)]);
    };

    return (
      <input
        ref={ref}
        type="range"
        min={min}
        max={max}
        step={step}
        value={currentValue}
        onChange={handleChange}
        onMouseUp={handleCommit}
        onTouchEnd={handleCommit}
        onKeyUp={handleCommit}
        className={cn("w-full accent-primary", className)}
        {...props}
      />
    );
  }
);

Slider.displayName = "Slider";
