import { greet as original } from "./mod.ts";

export function greet(n: number): string {
  return original(n + 1);
}
