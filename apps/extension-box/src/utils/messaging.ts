import type { ExtensionMessage, MessageType } from '../types/index.js';

// Отправка сообщения в background script
export function sendToBackground<T = unknown>(
  type: MessageType, 
  payload?: unknown
): Promise<T> {
  return new Promise((resolve, reject) => {
    chrome.runtime.sendMessage({ type, payload }, (response) => {
      if (chrome.runtime.lastError) {
        reject(new Error(chrome.runtime.lastError.message));
        return;
      }
      resolve(response as T);
    });
  });
}

// Отправка сообщения в offscreen document
export async function sendToOffscreen<T = unknown>(
  type: MessageType,
  payload?: unknown
): Promise<T> {
  return chrome.runtime.sendMessage({ type, payload, target: 'offscreen' });
}

// Создание обработчика сообщений
export function createMessageHandler(
  handlers: Partial<Record<MessageType, (payload: unknown) => Promise<unknown> | unknown>>
) {
  return (
    message: ExtensionMessage & { target?: string },
    _sender: chrome.runtime.MessageSender,
    sendResponse: (response?: unknown) => void
  ): boolean => {
    const handler = handlers[message.type];
    
    if (!handler) {
      return false;
    }

    const result = handler(message.payload);
    
    if (result instanceof Promise) {
      result
        .then(sendResponse)
        .catch((error) => sendResponse({ error: error.message }));
      return true; // Асинхронный ответ
    }
    
    sendResponse(result);
    return false;
  };
}
