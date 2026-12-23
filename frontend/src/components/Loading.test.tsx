import { act, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';

import Loading from './Loading';

describe('Loading', () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  test('explains a slow load, but only once it is slow', () => {
    render(<Loading />);

    act(() => vi.advanceTimersByTime(2900));
    expect(screen.getByRole('status')).toHaveTextContent(/^Loading…$/);
    expect(screen.queryByRole('img')).not.toBeInTheDocument();

    act(() => vi.advanceTimersByTime(200));
    expect(screen.getByRole('status')).toHaveTextContent(
      /Waking up the demo.*goes to sleep.*Thank you for your patience/,
    );
    expect(screen.getByRole('img', { name: 'A hamster running in its wheel' })).toBeVisible();
  });
});
