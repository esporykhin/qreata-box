import { GENERATED_CONFIG } from './generated-config.js';

export const CONFIG = {
  PRODUCT_NAME: GENERATED_CONFIG.PRODUCT_NAME,
  BOX_APP_URL: GENERATED_CONFIG.BOX_APP_URL.replace(/\/+$/, ''),
  BOX_API_URL: GENERATED_CONFIG.BOX_API_URL.replace(/\/+$/, '')
} as const;
