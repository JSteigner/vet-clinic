import { ApolloLink } from '@apollo/client';
import { print } from 'graphql';
import type { Channel, Socket } from 'phoenix';
import { Observable } from 'rxjs';

type DocReply = { subscriptionId: string };
// @types/phoenix types socket messages as a bare `object`.
type SocketMessage = { topic: string; event: string; payload: { result: ApolloLink.Result } };

/**
 * An Apollo link for GraphQL subscriptions over Absinthe's Phoenix channel
 * protocol: join the `__absinthe__:control` channel, push each subscription
 * as a `doc`, then receive `subscription:data` messages on the topic named by
 * the returned subscription ID.
 *
 * The server forgets subscriptions when a connection is lost, and phoenix
 * rejoins only the channel, so each one is pushed again after a rejoin.
 * `onResume` is called once it's live again, to catch up on what was missed.
 */
export const createAbsintheLink = (socket: Socket, onResume?: () => void): ApolloLink => {
  let control: Channel | null = null;
  // Starts each current subscription; run on every (re)join.
  const starts = new Set<() => void>();

  // Connect lazily, so pages without subscriptions never open the socket.
  const controlChannel = (): Channel => {
    if (!control) {
      socket.connect();
      control = socket.channel('__absinthe__:control');
      control.join().receive('ok', () => starts.forEach((start) => start()));
    }

    return control;
  };

  return new ApolloLink(
    (operation) =>
      new Observable<ApolloLink.Result>((observer) => {
        const channel = controlChannel();
        let subscriptionId: string | null = null;
        let started = false;
        let closed = false;

        const messageRef = socket.onMessage((message) => {
          const { topic, event, payload } = message as SocketMessage;

          if (topic === subscriptionId && event === 'subscription:data') {
            observer.next(payload.result);
          }
        });

        const start = () => {
          const resuming = started;
          started = true;

          channel
            .push('doc', { query: print(operation.query), variables: operation.variables })
            .receive('ok', (reply: DocReply) => {
              // Unsubscribed before the server replied: stop it right away.
              if (closed) {
                channel.push('unsubscribe', { subscriptionId: reply.subscriptionId });
                return;
              }

              subscriptionId = reply.subscriptionId;
              if (resuming) onResume?.();
            })
            .receive('error', (reply: unknown) => {
              observer.error(new Error(`Subscription failed: ${JSON.stringify(reply)}`));
            });
        };

        starts.add(start);
        // Otherwise the next join starts it.
        if (channel.state === 'joined') start();

        return () => {
          closed = true;
          starts.delete(start);
          socket.off([messageRef]);

          if (subscriptionId) channel.push('unsubscribe', { subscriptionId });
        };
      }),
  );
};
