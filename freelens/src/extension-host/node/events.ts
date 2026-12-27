/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

type Listener = (...args: any[]) => void;

/** The part of the `EventEmitter` of Node that renderer code of the host uses. */
export class EventEmitter {
  readonly #listeners = new Map<string | symbol, { listener: Listener; run: Listener }[]>();

  on(event: string | symbol, listener: Listener): this {
    return this.#add(event, listener, listener);
  }

  once(event: string | symbol, listener: Listener): this {
    const run: Listener = (...args) => {
      this.off(event, listener);
      listener.apply(this, args);
    };

    return this.#add(event, listener, run);
  }

  off(event: string | symbol, listener: Listener): this {
    const entries = this.#listeners.get(event) ?? [];
    const index = entries.findLastIndex((entry) => entry.listener === listener);

    if (index >= 0) {
      this.#set(event, entries.toSpliced(index, 1));
    }

    return this;
  }

  addListener(event: string | symbol, listener: Listener): this {
    return this.on(event, listener);
  }

  removeListener(event: string | symbol, listener: Listener): this {
    return this.off(event, listener);
  }

  removeAllListeners(event?: string | symbol): this {
    for (const name of event === undefined ? [...this.#listeners.keys()] : [event]) {
      this.#set(name, []);
    }

    return this;
  }

  listenerCount(event: string | symbol): number {
    return this.#listeners.get(event)?.length ?? 0;
  }

  setMaxListeners(): this {
    return this;
  }

  emit(event: string | symbol, ...args: unknown[]): boolean {
    const entries = this.#listeners.get(event) ?? [];

    for (const { run } of entries) {
      run.apply(this, args);
    }

    return entries.length > 0;
  }

  /** The first listener of an event came, or the last one went. */
  protected onListeningChange(_event: string | symbol, _isListening: boolean): void {}

  #add(event: string | symbol, listener: Listener, run: Listener): this {
    this.#set(event, [...(this.#listeners.get(event) ?? []), { listener, run }]);

    return this;
  }

  #set(event: string | symbol, entries: { listener: Listener; run: Listener }[]) {
    const wasListening = this.listenerCount(event) > 0;

    if (entries.length > 0) {
      this.#listeners.set(event, entries);
    } else {
      this.#listeners.delete(event);
    }

    if (wasListening !== entries.length > 0) {
      this.onListeningChange(event, entries.length > 0);
    }
  }
}

export default EventEmitter;
