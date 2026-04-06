"use client";

import { memo, useState } from "react";
import { useTranslations } from "next-intl";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { Label } from "@/components/ui/label";
import { Slider } from "@/components/ui/slider";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { cn } from "@/lib/utils";
import { Check, Focus, Image as ImageIcon, Palette, Sparkles, Square, Trash2 } from "lucide-react";
import type { VideoBackgroundState, VideoZoomRegion } from "@qreata-box/contracts";

const PRESET_COLORS = [
  "#000000", "#1a1a2e", "#16213e", "#0f3460",
  "#1e3a5f", "#2d4a3e", "#3d3d3d", "#4a4a4a",
  "#ffffff", "#f5f5f5", "#e8e8e8", "#d4d4d4",
  "#ff6b6b", "#feca57", "#48dbfb", "#ff9ff3",
  "#54a0ff", "#5f27cd", "#00d2d3", "#1dd1a1"
];

const PRESET_GRADIENTS = [
  { from: "#667eea", to: "#764ba2", name: "Purple" },
  { from: "#f093fb", to: "#f5576c", name: "Pink" },
  { from: "#4facfe", to: "#00f2fe", name: "Blue" },
  { from: "#43e97b", to: "#38f9d7", name: "Green" },
  { from: "#fa709a", to: "#fee140", name: "Sunset" },
  { from: "#a8edea", to: "#fed6e3", name: "Soft" },
  { from: "#ff0844", to: "#ffb199", name: "Coral" },
  { from: "#30cfd0", to: "#330867", name: "Ocean" }
];

interface EffectsPanelProps {
  zoomRegions: VideoZoomRegion[];
  selectedRegionId: string | null;
  onSelectRegion: (id: string | null) => void;
  onUpdateRegion: (id: string, updates: Partial<VideoZoomRegion>) => void;
  onCommitRegion: (id: string, updates: Partial<VideoZoomRegion>) => void;
  onDeleteRegion: (id: string) => void;
  background: VideoBackgroundState;
  onBackgroundChange: (config: VideoBackgroundState) => void;
  videoPadding: number;
  onVideoPaddingChange: (padding: number) => void;
  videoBorderRadius: number;
  onVideoBorderRadiusChange: (radius: number) => void;
}

function formatTime(seconds: number) {
  if (!seconds || Number.isNaN(seconds) || !Number.isFinite(seconds)) {
    return "0:00";
  }

  return `${Math.floor(seconds / 60)}:${Math.floor(seconds % 60).toString().padStart(2, "0")}`;
}

export const EffectsPanel = memo(function EffectsPanel({
  zoomRegions,
  selectedRegionId,
  onSelectRegion,
  onUpdateRegion,
  onCommitRegion,
  onDeleteRegion,
  background,
  onBackgroundChange,
  videoPadding,
  onVideoPaddingChange,
  videoBorderRadius,
  onVideoBorderRadiusChange
}: EffectsPanelProps) {
  const te = useTranslations("effects");
  const selectedRegion = zoomRegions.find((region) => region.id === selectedRegionId);
  const [activeTab, setActiveTab] = useState("zoom");

  return (
    <div className="flex h-full flex-col overflow-hidden bg-background">
      <Tabs value={activeTab} onValueChange={setActiveTab} className="flex min-h-0 flex-1 flex-col">
        <div className="shrink-0 border-b px-4 py-2">
          <TabsList className="grid w-full grid-cols-2">
            <TabsTrigger value="zoom" className="text-xs">
              <Focus className="mr-1.5 h-3.5 w-3.5" />
              Zoom
            </TabsTrigger>
            <TabsTrigger value="style" className="text-xs">
              <Palette className="mr-1.5 h-3.5 w-3.5" />
              Стиль
            </TabsTrigger>
          </TabsList>
        </div>

        <div className="min-h-0 flex-1 overflow-auto">
          <TabsContent value="zoom" className="m-0 space-y-4 p-4">
            {zoomRegions.length === 0 ? (
              <div className="py-8 text-center text-muted-foreground">
                <Focus className="mx-auto mb-3 h-10 w-10 opacity-50" />
                <p className="text-sm">Нет zoom регионов</p>
                <p className="mt-1 text-xs">Включите режим Zoom на таймлайне и создайте регион</p>
              </div>
            ) : (
              <>
                <div className="space-y-2">
                  <Label className="text-xs text-muted-foreground">Регионы ({zoomRegions.length})</Label>
                  {zoomRegions.map((region, index) => (
                    <div
                      key={region.id}
                      className={cn(
                        "cursor-pointer rounded-lg border p-3 transition-colors",
                        selectedRegionId === region.id
                          ? "border-violet-500 bg-violet-50"
                          : "border-border hover:border-violet-300 hover:bg-muted/50"
                      )}
                      onClick={() => onSelectRegion(selectedRegionId === region.id ? null : region.id)}
                    >
                      <div className="flex items-center justify-between">
                        <div className="flex items-center gap-2">
                          <div className="flex h-6 w-6 items-center justify-center rounded bg-violet-500 text-xs font-medium text-white">
                            {index + 1}
                          </div>
                          <div>
                            <div className="text-sm font-medium">
                              {formatTime(region.startTime)} → {formatTime(region.endTime)}
                            </div>
                            <div className="text-xs text-muted-foreground">
                              {Math.round(region.zoom * 100)}% • Фокус: {Math.round(region.x)}%, {Math.round(region.y)}%
                            </div>
                          </div>
                        </div>
                        <Button
                          variant="ghost"
                          size="icon"
                          className="h-7 w-7 text-muted-foreground hover:text-destructive"
                          onClick={(event) => {
                            event.stopPropagation();
                            onDeleteRegion(region.id);
                          }}
                        >
                          <Trash2 className="h-3.5 w-3.5" />
                        </Button>
                      </div>
                    </div>
                  ))}
                </div>

                {selectedRegion ? (
                  <div className="space-y-4 border-t pt-4">
                    <Label className="text-xs text-muted-foreground">Настройки региона</Label>

                    <div className="space-y-2">
                      <div className="flex items-center justify-between">
                        <Label className="text-sm">Уровень zoom</Label>
                        <span className="text-sm text-muted-foreground">{Math.round(selectedRegion.zoom * 100)}%</span>
                      </div>
                      <Slider
                        value={[selectedRegion.zoom]}
                        min={1.2}
                        max={4}
                        step={0.1}
                        onValueChange={([value]: number[]) => onUpdateRegion(selectedRegion.id, { zoom: value })}
                        onValueCommit={([value]: number[]) => onCommitRegion(selectedRegion.id, { zoom: value })}
                      />
                    </div>

                    <div className="space-y-2">
                      <Label className="text-sm">Точка фокуса</Label>
                      <div className="grid grid-cols-2 gap-2">
                        <div>
                          <Label className="text-xs text-muted-foreground">X</Label>
                          <div className="flex items-center gap-2">
                            <Slider
                              value={[selectedRegion.x]}
                              min={0}
                              max={100}
                              step={1}
                              onValueChange={([value]: number[]) => onUpdateRegion(selectedRegion.id, { x: value })}
                              onValueCommit={([value]: number[]) => onCommitRegion(selectedRegion.id, { x: value })}
                              className="flex-1"
                            />
                            <span className="w-8 text-xs">{Math.round(selectedRegion.x)}%</span>
                          </div>
                        </div>
                        <div>
                          <Label className="text-xs text-muted-foreground">Y</Label>
                          <div className="flex items-center gap-2">
                            <Slider
                              value={[selectedRegion.y]}
                              min={0}
                              max={100}
                              step={1}
                              onValueChange={([value]: number[]) => onUpdateRegion(selectedRegion.id, { y: value })}
                              onValueCommit={([value]: number[]) => onCommitRegion(selectedRegion.id, { y: value })}
                              className="flex-1"
                            />
                            <span className="w-8 text-xs">{Math.round(selectedRegion.y)}%</span>
                          </div>
                        </div>
                      </div>
                    </div>

                    <div className="space-y-2">
                      <Label className="text-sm">Плавность</Label>
                      <div className="grid grid-cols-2 gap-2">
                        <div>
                          <Label className="text-xs text-muted-foreground">Вход</Label>
                          <Slider
                            value={[selectedRegion.easeIn]}
                            min={0}
                            max={1}
                            step={0.1}
                            onValueChange={([value]: number[]) => onUpdateRegion(selectedRegion.id, { easeIn: value })}
                            onValueCommit={([value]: number[]) => onCommitRegion(selectedRegion.id, { easeIn: value })}
                          />
                        </div>
                        <div>
                          <Label className="text-xs text-muted-foreground">Выход</Label>
                          <Slider
                            value={[selectedRegion.easeOut]}
                            min={0}
                            max={1}
                            step={0.1}
                            onValueChange={([value]: number[]) => onUpdateRegion(selectedRegion.id, { easeOut: value })}
                            onValueCommit={([value]: number[]) => onCommitRegion(selectedRegion.id, { easeOut: value })}
                          />
                        </div>
                      </div>
                    </div>
                  </div>
                ) : null}
              </>
            )}
          </TabsContent>

          <TabsContent value="style" className="m-0 space-y-6 p-4">
            <div className="space-y-3">
              <Label className="text-sm font-medium">Фон</Label>

              <div className="grid grid-cols-4 gap-1">
                {[
                  { type: "solid" as const, icon: Square, label: te("solid") },
                  { type: "gradient" as const, icon: Sparkles, label: te("gradient") },
                  { type: "blur" as const, icon: Focus, label: te("blur") },
                  { type: "image" as const, icon: ImageIcon, label: te("image") }
                ].map(({ type, icon: Icon, label }) => (
                  <Button
                    key={type}
                    variant={background.type === type ? "default" : "outline"}
                    size="sm"
                    className="h-auto flex-col gap-1 py-2"
                    onClick={() => onBackgroundChange({ ...background, type })}
                  >
                    <Icon className="h-4 w-4" />
                    <span className="text-[10px]">{label}</span>
                  </Button>
                ))}
              </div>

              {background.type === "solid" ? (
                <div className="space-y-2">
                  <Label className="text-xs text-muted-foreground">Цвет фона</Label>
                  <div className="grid grid-cols-5 gap-1.5">
                    {PRESET_COLORS.map((color) => (
                      <button
                        key={color}
                        className={cn(
                          "aspect-square w-full rounded-md border-2 transition-all",
                          background.color === color
                            ? "border-primary ring-2 ring-primary/20"
                            : "border-transparent hover:border-muted-foreground/30"
                        )}
                        style={{ backgroundColor: color }}
                        onClick={() => onBackgroundChange({ ...background, color })}
                      >
                        {background.color === color ? (
                          <Check
                            className={cn(
                              "mx-auto h-3 w-3",
                              ["#ffffff", "#f5f5f5", "#e8e8e8", "#d4d4d4"].includes(color) ? "text-black" : "text-white"
                            )}
                          />
                        ) : null}
                      </button>
                    ))}
                  </div>
                  <div className="flex items-center gap-2">
                    <Input
                      type="color"
                      value={background.color || "#000000"}
                      onChange={(event) => onBackgroundChange({ ...background, color: event.target.value })}
                      className="h-8 w-10 cursor-pointer p-0.5"
                    />
                    <Input
                      value={background.color || "#000000"}
                      onChange={(event) => onBackgroundChange({ ...background, color: event.target.value })}
                      className="h-8 flex-1 font-mono text-xs"
                    />
                  </div>
                </div>
              ) : null}

              {background.type === "gradient" ? (
                <div className="space-y-3">
                  <Label className="text-xs text-muted-foreground">Готовые градиенты</Label>
                  <div className="grid grid-cols-4 gap-1.5">
                    {PRESET_GRADIENTS.map((gradient) => (
                      <button
                        key={gradient.name}
                        className={cn(
                          "aspect-square w-full rounded-md border-2 transition-all",
                          background.gradientFrom === gradient.from && background.gradientTo === gradient.to
                            ? "border-primary ring-2 ring-primary/20"
                            : "border-transparent hover:border-muted-foreground/30"
                        )}
                        style={{ background: `linear-gradient(135deg, ${gradient.from}, ${gradient.to})` }}
                        onClick={() =>
                          onBackgroundChange({
                            ...background,
                            gradientFrom: gradient.from,
                            gradientTo: gradient.to
                          })
                        }
                        title={gradient.name}
                      />
                    ))}
                  </div>
                  <div className="space-y-2">
                    <div className="flex items-center gap-2">
                      <Label className="w-12 text-xs">От:</Label>
                      <Input
                        type="color"
                        value={background.gradientFrom || "#667eea"}
                        onChange={(event) => onBackgroundChange({ ...background, gradientFrom: event.target.value })}
                        className="h-8 w-10 cursor-pointer p-0.5"
                      />
                      <Input
                        value={background.gradientFrom || "#667eea"}
                        onChange={(event) => onBackgroundChange({ ...background, gradientFrom: event.target.value })}
                        className="h-8 flex-1 font-mono text-xs"
                      />
                    </div>
                    <div className="flex items-center gap-2">
                      <Label className="w-12 text-xs">До:</Label>
                      <Input
                        type="color"
                        value={background.gradientTo || "#764ba2"}
                        onChange={(event) => onBackgroundChange({ ...background, gradientTo: event.target.value })}
                        className="h-8 w-10 cursor-pointer p-0.5"
                      />
                      <Input
                        value={background.gradientTo || "#764ba2"}
                        onChange={(event) => onBackgroundChange({ ...background, gradientTo: event.target.value })}
                        className="h-8 flex-1 font-mono text-xs"
                      />
                    </div>
                  </div>
                </div>
              ) : null}

              {background.type === "blur" ? (
                <div className="space-y-2">
                  <div className="flex items-center justify-between">
                    <Label className="text-xs text-muted-foreground">Сила размытия</Label>
                    <span className="text-xs text-muted-foreground">{background.blurAmount || 20}px</span>
                  </div>
                  <Slider
                    value={[background.blurAmount || 20]}
                    min={5}
                    max={50}
                    step={1}
                    onValueChange={([value]: number[]) => onBackgroundChange({ ...background, blurAmount: value })}
                  />
                  <p className="text-xs text-muted-foreground">Фон будет размытой копией видео</p>
                </div>
              ) : null}

              {background.type === "image" ? (
                <div className="space-y-2">
                  <Label className="text-xs text-muted-foreground">URL изображения</Label>
                  <Input
                    value={background.imageUrl || ""}
                    onChange={(event) => onBackgroundChange({ ...background, imageUrl: event.target.value })}
                    placeholder="https://..."
                    className="h-8 text-xs"
                  />
                  <p className="text-xs text-muted-foreground">Вставьте ссылку на изображение для фона</p>
                </div>
              ) : null}
            </div>

            <div className="space-y-3 border-t pt-4">
              <Label className="text-sm font-medium">Стиль видео</Label>

              <div className="space-y-2">
                <div className="flex items-center justify-between">
                  <Label className="text-xs text-muted-foreground">Отступы</Label>
                  <span className="text-xs text-muted-foreground">{videoPadding}px</span>
                </div>
                <Slider
                  value={[videoPadding]}
                  min={0}
                  max={100}
                  step={4}
                  onValueChange={([value]: number[]) => onVideoPaddingChange(value)}
                />
              </div>

              <div className="space-y-2">
                <div className="flex items-center justify-between">
                  <Label className="text-xs text-muted-foreground">Скругление углов</Label>
                  <span className="text-xs text-muted-foreground">{videoBorderRadius}px</span>
                </div>
                <Slider
                  value={[videoBorderRadius]}
                  min={0}
                  max={48}
                  step={2}
                  onValueChange={([value]: number[]) => onVideoBorderRadiusChange(value)}
                />
              </div>

              <div
                className="relative aspect-video overflow-hidden"
                style={{
                  background:
                    background.type === "solid"
                      ? background.color
                      : background.type === "gradient"
                        ? `linear-gradient(${background.gradientAngle || 135}deg, ${background.gradientFrom || "#667eea"}, ${background.gradientTo || "#764ba2"})`
                        : "#1a1a2e",
                  padding: `${Math.round(videoPadding / 4)}px`
                }}
              >
                <div className="h-full w-full bg-slate-300" style={{ borderRadius: `${Math.round(videoBorderRadius / 4)}px` }} />
              </div>
            </div>
          </TabsContent>
        </div>
      </Tabs>
    </div>
  );
});
