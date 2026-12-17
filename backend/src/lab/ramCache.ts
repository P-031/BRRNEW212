// RAM Cache ของแล็บ ใช้ Map ของ JavaScript ล้วนๆ (ไม่ต้องลงแพ็กเกจเพิ่ม)
// Map จำลำดับการใส่ไว้เสมอ: ตัวแรก = ถูกใช้นานสุด (LRU จะดีดตัวนี้ออก), ตัวท้าย = เพิ่งถูกใช้

type Entry = {
  value: unknown;
  expiresAt: number; // เวลา (มิลลิวินาที) ที่ข้อมูลนี้หมดอายุ
};

export const DEFAULT_TTL_MS = 30_000; // อายุ cache เริ่มต้น 30 วินาที

export class RamCache {
  private store = new Map<string, Entry>();
  private hits = 0;
  private misses = 0;
  private evictions = 0;

  constructor(
    private readonly maxEntries: number,
    private readonly ttlMs: number = DEFAULT_TTL_MS,
  ) {}

  // อ่านจาก cache: เจอและยังไม่หมดอายุ = Hit, ไม่เจอหรือหมดอายุ = Miss
  get<T>(key: string): T | undefined {
    const entry = this.store.get(key);

    if (!entry) {
      this.misses++;
      return undefined;
    }

    if (Date.now() > entry.expiresAt) {
      this.store.delete(key); // หมด TTL แล้ว ลบทิ้ง
      this.misses++;
      return undefined;
    }

    // LRU: เพิ่งถูกใช้ ย้ายไปไว้ท้าย Map จะได้ไม่โดนดีดออกก่อน
    this.store.delete(key);
    this.store.set(key, entry);
    this.hits++;
    return entry.value as T;
  }

  // เก็บลง cache พร้อมตั้งเวลาหมดอายุ = ตอนนี้ + ttlMs
  set<T>(key: string, value: T, ttlMs: number = this.ttlMs): void {
    this.store.delete(key); // ถ้ามี key เดิม ให้เอาออกก่อน แล้วใส่ใหม่ที่ท้าย

    if (this.store.size >= this.maxEntries) {
      const oldestKey = this.store.keys().next().value; // ตัวแรกของ Map
      if (oldestKey !== undefined) {
        this.store.delete(oldestKey); // LRU eviction
        this.evictions++;
        console.log(`[ram-cache] เต็มแล้ว ดีดออก: ${oldestKey}`);
      }
    }

    this.store.set(key, { value, expiresAt: Date.now() + ttlMs });
  }

  // ลบ cache 1 key (ใช้ตอนข้อมูลเปลี่ยน = Invalidation)
  delete(key: string): boolean {
    return this.store.delete(key);
  }

  // ล้าง cache ทั้งหมด
  clear(): void {
    this.store.clear();
  }

  // สถิติไว้ดูว่า cache ทำงานดีแค่ไหน
  stats() {
    const now = Date.now();
    const total = this.hits + this.misses;
    return {
      hits: this.hits,
      misses: this.misses,
      hitRate: total === 0 ? "0%" : `${Math.round((this.hits / total) * 100)}%`,
      evictions: this.evictions,
      keys: [...this.store.entries()].map(([key, entry]) => ({
        key,
        expiresInSec: Math.max(0, Math.round((entry.expiresAt - now) / 1000)),
      })),
      size: this.store.size,
      maxEntries: this.maxEntries,
      ttlMs: this.ttlMs,
      ttlSec: this.ttlMs / 1000,
      ramUsedMB: Math.round((process.memoryUsage().heapUsed / 1024 / 1024) * 10) / 10,
    };
  }
}

// cache กลางของแล็บ เก็บได้สูงสุด 2 key (มี 5 ปี) เพื่อให้เห็นการดีดออกแบบ LRU ชัดๆ
export const ramCache = new RamCache(2, DEFAULT_TTL_MS);
