import { cn } from "@/lib/utils";

interface ProgressProps {
  className?: string;
  value?: number;
}

export function Progress({ className, value = 0 }: ProgressProps) {
  const normalized = Math.max(0, Math.min(100, value));

  return (
    <div className={cn("relative h-4 w-full overflow-hidden rounded-full bg-secondary", className)}>
      <div
        className="h-full w-full bg-primary transition-all"
        style={{ transform: `translateX(-${100 - normalized}%)` }}
      />
    </div>
  );
}
