import { DarkTheme, DefaultTheme, Stack, ThemeProvider } from 'expo-router';
import * as SplashScreen from 'expo-splash-screen';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';

import { Colors } from '@/constants/theme';
import { useColorScheme } from '@/hooks/use-color-scheme';
import { AuthProvider, useAuth } from '@/lib/auth';
import { ThemePreferenceProvider } from '@/lib/theme-preference';

SplashScreen.preventAutoHideAsync();

// Navigation chrome (screen backgrounds during transitions, modal sheets) uses the app's own tokens.
const navThemes = {
  light: {
    ...DefaultTheme,
    colors: { ...DefaultTheme.colors, primary: Colors.light.accent, background: Colors.light.background, card: Colors.light.background, text: Colors.light.text, border: Colors.light.border },
  },
  dark: {
    ...DarkTheme,
    colors: { ...DarkTheme.colors, primary: Colors.dark.accent, background: Colors.dark.background, card: Colors.dark.background, text: Colors.dark.text, border: Colors.dark.border },
  },
};

export default function RootLayout() {
  return (
    <ThemePreferenceProvider>
      <ThemedRoot />
    </ThemePreferenceProvider>
  );
}

function ThemedRoot() {
  const scheme = useColorScheme();
  return (
    <ThemeProvider value={navThemes[scheme]}>
      <StatusBar style={scheme === 'dark' ? 'light' : 'dark'} />
      <AuthProvider>
        <RootStack />
      </AuthProvider>
    </ThemeProvider>
  );
}

function RootStack() {
  const { ready, session, profile } = useAuth();

  useEffect(() => {
    if (ready) SplashScreen.hideAsync();
  }, [ready]);

  if (!ready) return null;

  const signedIn = !!session;
  const hasName = !!profile?.name;

  return (
    <Stack screenOptions={{ headerShown: false }}>
      <Stack.Protected guard={!signedIn}>
        <Stack.Screen name="sign-in" />
      </Stack.Protected>
      <Stack.Protected guard={signedIn && !hasName}>
        <Stack.Screen name="profile-setup" />
      </Stack.Protected>
      <Stack.Protected guard={signedIn && hasName}>
        <Stack.Screen name="(tabs)" />
        <Stack.Screen name="space/new" options={{ presentation: 'modal' }} />
        <Stack.Screen name="space/[id]/index" />
        <Stack.Screen name="space/[id]/info" />
        <Stack.Screen name="space/[id]/log" options={{ presentation: 'modal' }} />
        <Stack.Screen name="space/[id]/board" />
        <Stack.Screen name="space/[id]/admin" />
        <Stack.Screen name="join/index" options={{ presentation: 'modal' }} />
        <Stack.Screen name="join/[code]" />
        <Stack.Screen name="dm/new" options={{ presentation: 'modal' }} />
        <Stack.Screen name="dm/[id]" />
      </Stack.Protected>
    </Stack>
  );
}
