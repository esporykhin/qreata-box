export interface GenerationScenario {
  id: string;
  userId: string | null;
  name: string;
  description: string | null;
  systemPrompt: string;
  modelId: string;
  temperature: number;
  maxTokens: number;
  isSystem: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface GeneratedDocument {
  id: string;
  videoId: string;
  scenarioId: string | null;
  scenarioName: string;
  title: string;
  content: string;
  modelUsed: string;
  tokensUsed: number | null;
  isPublic: boolean;
  isCustom: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface CreateScenarioRequest {
  name: string;
  description?: string;
  systemPrompt: string;
  modelId?: string;
  temperature?: number;
  maxTokens?: number;
}

export interface UpdateScenarioRequest {
  name?: string;
  description?: string;
  systemPrompt?: string;
  modelId?: string;
  temperature?: number;
  maxTokens?: number;
}

export interface ScenariosResponse {
  scenarios: GenerationScenario[];
}

export interface CreateCustomDocumentRequest {
  videoId: string;
  title: string;
  content: string;
  isPublic?: boolean;
}

export interface UpdateDocumentRequest {
  title?: string;
  content?: string;
  isPublic?: boolean;
}

export interface DocumentsResponse {
  documents: GeneratedDocument[];
}

export interface GenerateContentRequest {
  videoId: string;
  scenarioId: string;
}

export interface GenerateContentResponse {
  success: boolean;
  document: GeneratedDocument;
}

export interface StreamStartEvent {
  type: "start";
  scenarioName: string;
  model: string;
}

export interface StreamChunkEvent {
  type: "chunk";
  content: string;
}

export interface StreamDoneEvent {
  type: "done";
  document: GeneratedDocument;
}

export interface StreamErrorEvent {
  type: "error";
  error: string;
  code?: string;
}

export type StreamEvent = StreamStartEvent | StreamChunkEvent | StreamDoneEvent | StreamErrorEvent;

export type LlmProvider = "openrouter" | "openai" | "custom";

export interface LlmSettings {
  provider: LlmProvider;
  baseUrl: string;
  apiKey: string;
  chaptersModel: string;
  documentsModel: string;
}

export interface LlmSettingsResponse {
  settings: LlmSettings;
}

export interface UpdateLlmSettingsRequest {
  provider: LlmProvider;
  baseUrl: string;
  apiKey?: string;
  chaptersModel: string;
  documentsModel: string;
}

export interface LlmModelItem {
  id: string;
  name: string;
}

export interface LlmModelsResponse {
  models: LlmModelItem[];
  error?: string;
}

export interface BrandingSettings {
  productName: string;
  hasLogo: boolean;
}

export interface BrandingSettingsResponse {
  settings: BrandingSettings;
}

export interface UpdateBrandingRequest {
  productName?: string;
}
