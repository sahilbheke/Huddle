import { useEffect, useState } from 'react';

import { useThemePreference } from '@/lib/theme-preference';

/**
 * To support static rendering, this value needs to be re-calculated on the client side for web
 */
export function useColorScheme() {
  const [hasHydrated, setHasHydrated] = useState(false);

  useEffect(() => {
    // Runs once after hydration so the first web render matches the server output.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setHasHydrated(true);
  }, []);

  const { scheme } = useThemePreference();

  if (hasHydrated) {
    return scheme;
  }

  return 'light';
}
