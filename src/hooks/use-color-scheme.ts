import { useThemePreference } from '@/lib/theme-preference';

/** The app's active color scheme: the user's Appearance choice, or the phone's setting. */
export function useColorScheme() {
  return useThemePreference().scheme;
}
