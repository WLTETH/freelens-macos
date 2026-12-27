/**
 * Copyright (c) Freelens Authors. All rights reserved.
 * Licensed under MIT License. See LICENSE in root directory for more information.
 */

/**
 * The structured clone types as JSON text, for the IPC of the extension host
 * of the native macOS app. Plain JSON cannot carry them, and `Renderer.Ipc`
 * and `Main.Ipc` promise structured cloning.
 *
 * A string, a finite number, a boolean and `null` are themselves. Everything
 * else is an array whose first element is a tag:
 *
 * - `["u"]` undefined, `["n", "NaN" | "Infinity" | "-Infinity" | "-0"]`,
 *   `["b", "<digits>"]` a bigint;
 * - `["o", key, value, …]` an object, `["a", length, index, value, …]` an
 *   array, which keeps holes, `["m", key, value, …]` a Map, `["s", value, …]`
 *   a Set;
 * - `["d", time | null]` a Date, `["r", source, flags]` a RegExp,
 *   `["e", name, message, stack, cause?]` an Error,
 *   `["w", primitive]` a String, Number, Boolean or BigInt object;
 * - `["x", base64]` an ArrayBuffer, `["v", type, base64]` a view on one, with
 *   the bytes of the view alone;
 * - `["#", n]` the object that was the n-th one to start in the text, which
 *   carries cycles and shared references.
 */
export function encodeStructuredClone(value: unknown): string {
  const seen = new Map<object, number>();

  const encode = (current: unknown): unknown => {
    switch (typeof current) {
      case "string":
      case "boolean":
        return current;
      case "undefined":
        return ["u"];
      case "number":
        return Number.isFinite(current) && !Object.is(current, -0)
          ? current
          : ["n", Object.is(current, -0) ? "-0" : String(current)];
      case "bigint":
        return ["b", String(current)];
      case "object":
        return current === null ? null : encodeObject(current);
      default:
        throw notCloneable(current);
    }
  };

  const encodeObject = (current: object): unknown => {
    const reference = seen.get(current);

    if (reference !== undefined) {
      return ["#", reference];
    }

    seen.set(current, seen.size);

    if (Array.isArray(current)) {
      return ["a", current.length, ...Object.keys(current).flatMap((key) => [key, encode(Reflect.get(current, key))])];
    }

    if (ArrayBuffer.isView(current)) {
      return [
        "v",
        tagOf(current),
        toBase64(new Uint8Array(current.buffer, current.byteOffset, current.byteLength) as Uint8Array),
      ];
    }

    // By the tag rather than `instanceof`, so that an object of another realm
    // counts, and an observable map or set of mobx too.
    switch (tagOf(current)) {
      case "Date": {
        const time = (current as Date).getTime();

        return ["d", Number.isNaN(time) ? null : time];
      }
      case "RegExp":
        return ["r", (current as RegExp).source, (current as RegExp).flags];
      case "Map": {
        const entries = [...(current as Map<unknown, unknown>)];

        return ["m", ...entries.flatMap(([key, item]) => [encode(key), encode(item)])];
      }
      case "Set":
        return ["s", ...[...(current as Set<unknown>)].map(encode)];
      case "ArrayBuffer":
        return ["x", toBase64(new Uint8Array(current as ArrayBuffer))];
      case "Error":
      case "DOMException": {
        const { name, message, stack, cause } = current as Error;

        return [
          "e",
          String(name),
          String(message),
          typeof stack === "string" ? stack : null,
          ...("cause" in current ? [encode(cause)] : []),
        ];
      }
      case "String":
      case "Number":
      case "Boolean":
      case "BigInt":
        return ["w", encode(current.valueOf())];
      case "Promise":
      case "WeakMap":
      case "WeakSet":
      case "WeakRef":
      case "Symbol":
      case "SharedArrayBuffer":
      case "MessagePort":
      case "Blob":
      case "File":
      case "Window":
        throw notCloneable(current);
    }

    // The class of the nodes of a document, which main does not have.
    const nodeClass: unknown = Reflect.get(globalThis, "Node");

    if (typeof nodeClass === "function" && current instanceof nodeClass) {
      throw notCloneable(current);
    }

    return ["o", ...Object.keys(current).flatMap((key) => [key, encode(Reflect.get(current, key))])];
  };

  return JSON.stringify(encode(value));
}

/** The value of a text that {@link encodeStructuredClone} made. */
export function decodeStructuredClone(text: string): unknown {
  const seen: object[] = [];

  const started = <T extends object>(object: T): T => {
    seen.push(object);

    return object;
  };

  const decode = (node: unknown): unknown => {
    if (!Array.isArray(node)) {
      if (typeof node === "object" && node !== null) {
        throw new TypeError("Not a structured clone text");
      }

      return node;
    }

    const [tag, first, second, third] = node;

    switch (tag) {
      case "u":
        return undefined;
      case "n":
        return Number(first);
      case "b":
        return BigInt(first);
      case "#":
        if (!Number.isInteger(first) || first < 0 || first >= seen.length) {
          throw new TypeError("Not a structured clone text");
        }

        return seen[first];
      case "a": {
        const array = started(new Array(first));

        for (let index = 2; index < node.length; index += 2) {
          define(array, node[index], decode(node[index + 1]));
        }

        return array;
      }
      case "o": {
        const object = started({});

        for (let index = 1; index < node.length; index += 2) {
          define(object, node[index], decode(node[index + 1]));
        }

        return object;
      }
      case "m": {
        const map = started(new Map());

        for (let index = 1; index < node.length; index += 2) {
          map.set(decode(node[index]), decode(node[index + 1]));
        }

        return map;
      }
      case "s": {
        const set = started(new Set());

        for (const item of node.slice(1)) {
          set.add(decode(item));
        }

        return set;
      }
      case "d":
        return started(new Date(first ?? Number.NaN));
      case "r":
        return started(new RegExp(first, second));
      case "e": {
        const error = started(new (errorTypes.get(first) ?? Error)(second));

        if (error.name !== first) {
          define(error, "name", first, false);
        }

        define(error, "stack", third ?? undefined, false);

        if (node.length > 4) {
          define(error, "cause", decode(node[4]), false);
        }

        return error;
      }
      case "w":
        return started(Object(decode(first)));
      case "x":
        return started(fromBase64(first).buffer);
      case "v": {
        const type = viewTypes.get(first);

        if (!type) {
          throw new TypeError(`Unknown view type ${JSON.stringify(first)}`);
        }

        return started(new type(fromBase64(second).buffer));
      }
      default:
        throw new TypeError("Not a structured clone text");
    }
  };

  return decode(JSON.parse(text));
}

// Defined rather than assigned, so that a key such as `__proto__` stays a key.
const define = (target: object, key: string, value: unknown, enumerable = true) =>
  Object.defineProperty(target, key, { value, enumerable, configurable: true, writable: true });

const tagOf = (value: object) => Object.prototype.toString.call(value).slice("[object ".length, -1);

const notCloneable = (value: unknown) => {
  const name = typeof value === "object" && value !== null ? `#<${tagOf(value)}>` : String(value);

  return new DOMException(`${name} could not be cloned.`, "DataCloneError");
};

const errorTypes = new Map<string, new (message: string) => Error>(
  [Error, EvalError, RangeError, ReferenceError, SyntaxError, TypeError, URIError].map((type) => [type.name, type]),
);

const viewTypes = new Map<string, new (buffer: ArrayBuffer) => ArrayBufferView>(
  [
    DataView,
    Int8Array,
    Uint8Array,
    Uint8ClampedArray,
    Int16Array,
    Uint16Array,
    Int32Array,
    Uint32Array,
    Float32Array,
    Float64Array,
    BigInt64Array,
    BigUint64Array,
  ].map((type) => [type.name, type]),
);

// `String.fromCharCode` takes each byte as an argument, and an engine limits
// the number of arguments.
const base64ChunkSize = 0x8000;

export function toBase64(bytes: Uint8Array): string {
  let binary = "";

  for (let start = 0; start < bytes.length; start += base64ChunkSize) {
    binary += String.fromCharCode(...bytes.subarray(start, start + base64ChunkSize));
  }

  return btoa(binary);
}

export function fromBase64(text: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(text), (character) => character.charCodeAt(0));
}
