import type { RecordingSettings } from '../types/index.js';

const SETTINGS_KEY = 'recording_settings';

const DEFAULT_SETTINGS: RecordingSettings = {
  source: 'screen',
  enableMicrophone: true,
  enableCamera: false,
  cameraPosition: 'bottom-right',
  audioQuality: 'medium',
  videoQuality: 'medium'
};

export async function getSettings(): Promise<RecordingSettings> {
  const result = await chrome.storage.local.get(SETTINGS_KEY);
  return result[SETTINGS_KEY] ?? DEFAULT_SETTINGS;
}

export async function saveSettings(settings: Partial<RecordingSettings>): Promise<RecordingSettings> {
  const current = await getSettings();
  const updated = { ...current, ...settings };
  await chrome.storage.local.set({ [SETTINGS_KEY]: updated });
  return updated;
}

export async function resetSettings(): Promise<RecordingSettings> {
  await chrome.storage.local.set({ [SETTINGS_KEY]: DEFAULT_SETTINGS });
  return DEFAULT_SETTINGS;
}
