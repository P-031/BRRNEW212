import type { Response } from "express";

export type Reply<T = undefined> = {
  status: number;
  body?: T;
  errorText?: string;
};

export function ok<T>(body: T, errorText?: string): Reply<T> {
  return errorText ? { status: 200, body, errorText } : { status: 200, body };
}

export function created<T>(body: T): Reply<T> {
  return { status: 201, body };
}

export function noContent(): Reply {
  return { status: 204 };
}

export function send<T>(res: Response, result: Reply<T>): void {
  if (result.errorText) res.locals.errorText = result.errorText;
  if (result.body === undefined) {
    res.status(result.status).send();
    return;
  }
  res.status(result.status).json(result.body);
}
