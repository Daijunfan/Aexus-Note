import { invoke, isTauri } from '@tauri-apps/api/core';

export interface UiBootstrap {
  skipOnboarding: boolean;
}

/** The native host owns environment flags; browser fixtures may seed the persisted preference. */
export async function getUiBootstrap(): Promise<UiBootstrap> {
  return isTauri() ? invoke<UiBootstrap>('get_ui_bootstrap') : { skipOnboarding: false };
}
