import { ApolloClient, ApolloLink, HttpLink, InMemoryCache } from '@apollo/client';
import { OperationTypeNode } from 'graphql';
import { Socket } from 'phoenix';

import { createAbsintheLink } from './absintheLink';

// Phoenix serves the built app, so the API is on the same origin by default.
// The Vite dev server sets VITE_API_URL (see .env.development), as does e2e.
const apiUrl: string = import.meta.env.VITE_API_URL ?? window.location.origin;

// Queries and mutations go over HTTP; subscriptions over the Phoenix socket.
const link = ApolloLink.split(
  ({ operationType }) => operationType === OperationTypeNode.SUBSCRIPTION,
  createAbsintheLink(new Socket(`${apiUrl.replace(/^http/, 'ws')}/socket`), () => {
    // Back after a lost connection: reload what's on screen, since changes were
    // missed. Each page shows its own query's error, so a failure needs no handling.
    client.refetchQueries({ include: 'active' }).catch(() => {});
  }),
  new HttpLink({ uri: `${apiUrl}/api/graphql` }),
);

export const client = new ApolloClient({ link, cache: new InMemoryCache() });
