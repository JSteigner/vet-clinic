import { useApolloClient } from '@apollo/client/react';
import { useEffect } from 'react';

import { todayInZone, useClinicTimeZone, watchDay } from './time';

/**
 * Reloads the data on screen when the clinic's day changes, so a page left
 * open overnight isn't out of date. Nothing unmounts, so forms keep what was
 * typed.
 */
export const useReloadOnNewDay = () => {
  const client = useApolloClient();
  const zone = useClinicTimeZone();

  useEffect(() => {
    if (!zone) return;

    let day = todayInZone(zone);

    return watchDay(zone, () => {
      const today = todayInZone(zone);
      if (today === day) return;

      day = today;
      // Each page shows its own query's error, so a failure needs no handling.
      client.refetchQueries({ include: 'active' }).catch(() => {});
    });
  }, [client, zone]);
};
