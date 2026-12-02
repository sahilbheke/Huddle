import AsyncStorage from '@react-native-async-storage/async-storage';
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import { Appearance, Platform, useColorScheme as useSystemColorScheme } from 'react-native';

/** What the user picked in Appearance settings. `system` follows the phone's light/dark setting. */
export type ThemePreference = 'system' | 'light' | 'dark';
export type ColorScheme = 'light' | 'dark';

const STORAGE_KEY = 'huddle.themePreference';
// Static web rendering has no window, so storage is only touched on the client.
const canStore = !(Platform.OS === 'web' && typeof window === 'undefined');

type Value = {
  preference: ThemePreference;
  setPreference: (p: ThemePreference) => void;
  /** The scheme actually in use after applying the preference. */
  scheme: ColorScheme;
};

const ThemePreferenceContext = createContext<Value | null>(null);

function applyNative(p: ThemePreference) {
  // Native-drawn chrome (tab bar, keyboard, alerts, date pickers) reads the app-level override.
  if (Platform.OS === 'web') return;
  Appearance.setColorScheme(p === 'system' ? 'unspecified' : p);
}

export function ThemePreferenceProvider({ children }: { children: ReactNode }) {
  const [preference, setPref] = useState<ThemePreference>('system');
  const system = useSystemColorScheme();

  useEffect(() => {
    if (!canStore) return;
    AsyncStorage.getItem(STORAGE_KEY).then((v) => {
      if (v === 'light' || v === 'dark') {
        setPref(v);
        applyNative(v);
      }
    });
  }, []);

  const setPreference = useCallback((p: ThemePreference) => {
    setPref(p);
    applyNative(p);
    if (canStore) AsyncStorage.setItem(STORAGE_KEY, p);
  }, []);

  // With a native override set, `system` reports the override, which is what we want anyway.
  const scheme: ColorScheme = preference === 'system' ? (system === 'dark' ? 'dark' : 'light') : preference;

  const value = useMemo(() => ({ preference, setPreference, scheme }), [preference, setPreference, scheme]);
  return <ThemePreferenceContext.Provider value={value}>{children}</ThemePreferenceContext.Provider>;
}

export function useThemePreference() {
  const ctx = useContext(ThemePreferenceContext);
  if (!ctx) throw new Error('useThemePreference must be used inside ThemePreferenceProvider');
  return ctx;
}
