import type { MockLink } from '@apollo/client/testing';
import { act, fireEvent, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { Route, Routes } from 'react-router';
import { afterEach, beforeEach, describe, expect, test, vi } from 'vitest';

import OwnersPage from '../features/owners/OwnersPage';
import { OWNERS } from '../features/owners/queries';
import LocationDisplay from '../test/LocationDisplay';
import { renderWithProviders } from '../test/render';
import Layout from './Layout';

const ownersQuery = (name: string): MockLink.MockedResponse => ({
  request: { query: OWNERS },
  result: {
    data: {
      owners: [
        { __typename: 'Owner', id: '20', name, email: 'a@example.com', phone: null, pets: [] },
      ],
    },
  },
});

const renderOwners = async () => {
  renderWithProviders(
    <Routes>
      <Route element={<Layout />}>
        <Route path="/owners" element={<OwnersPage />} />
      </Route>
    </Routes>,
    { mocks: [ownersQuery('Before midnight'), ownersQuery('After midnight')], route: '/owners' },
  );
  expect(await screen.findByText('Before midnight')).toBeInTheDocument();
  expect(await screen.findByText('Times in America/Chicago')).toBeInTheDocument();
};

describe('Layout', () => {
  beforeEach(() => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    vi.setSystemTime(new Date('2026-11-13T05:59:50Z'));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  test("reloads the page's data when the clinic day changes, keeping what was typed", async () => {
    const user = userEvent.setup({ advanceTimers: vi.advanceTimersByTime });
    await renderOwners();
    await user.click(screen.getByRole('button', { name: 'Add owner' }));
    await user.type(screen.getByLabelText('Name'), 'Cy Diaz');

    act(() => vi.advanceTimersByTime(30_000));

    expect(await screen.findByText('After midnight')).toBeInTheDocument();
    expect(screen.getByLabelText('Name')).toHaveValue('Cy Diaz');
  });

  test('keeps its data when someone returns on the same day', async () => {
    await renderOwners();

    fireEvent(document, new Event('visibilitychange'));
    await act(() => vi.advanceTimersByTimeAsync(1000));

    expect(screen.getByText('Before midnight')).toBeInTheDocument();
  });

  test('the title links to the schedule', async () => {
    const user = userEvent.setup({ advanceTimers: vi.advanceTimersByTime });
    renderWithProviders(
      <Routes>
        <Route element={<Layout />}>
          <Route path="*" element={<LocationDisplay />} />
        </Route>
      </Routes>,
      { route: '/owners' },
    );

    await user.click(screen.getByRole('link', { name: 'Vet Clinic' }));

    expect(screen.getByTestId('location')).toHaveTextContent(/^\/$/);
  });
});
