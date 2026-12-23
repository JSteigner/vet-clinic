import { useEffect, useState } from 'react';

import HamsterWheel from './HamsterWheel';

/** How long a load may take before it needs explaining. */
const SLOW_AFTER_MS = 3000;

/** A page's loading text. When it takes a while, it also says why. */
const Loading = ({ label = 'Loading…' }: { label?: string }) => {
  const [slow, setSlow] = useState(false);

  useEffect(() => {
    const timer = setTimeout(() => setSlow(true), SLOW_AFTER_MS);

    return () => clearTimeout(timer);
  }, []);

  return (
    <div role="status" className="space-y-2 text-slate-500">
      <p>{label}</p>
      {slow && (
        <div className="flex max-w-xl flex-col items-center gap-4 rounded-md bg-amber-50 p-4 text-sm text-amber-800 sm:flex-row">
          <HamsterWheel />
          <p>
            Waking up the demo. To keep hosting costs down, it goes to sleep when nobody is using
            it, so the first visit after a quiet spell can take up to 20 seconds. Thank you for your
            patience!
          </p>
        </div>
      )}
    </div>
  );
};

export default Loading;
