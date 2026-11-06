// How often /resend mails an address: at most once per interval. Entries older than the
// interval are dropped as new ones arrive, so the map stays small whatever is thrown at it.

export class ResendLimiter {
  private readonly last = new Map<string, number>();

  constructor(private readonly intervalMs: number) {}

  /** Whether `address` may be mailed at `now`; if so, it's counted from `now`. */
  allow(address: string, now: number): boolean {
    for (const [key, time] of this.last) if (now - time >= this.intervalMs) this.last.delete(key);
    if (this.last.has(address)) return false;
    this.last.set(address, now);
    return true;
  }

  /** Lets `address` try again at once (when the lookup itself failed). */
  forget(address: string): void {
    this.last.delete(address);
  }

  get size(): number {
    return this.last.size;
  }
}
