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
