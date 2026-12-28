// Host-delegated ECMA-402 Intl.* bridge for MoonJS.
// Defaults date formatting to explicit UTC unless the caller specifies `timeZone`,
// preventing unintended leakage of the host machine's local time zone.

const HAS_OWN = Object.prototype.hasOwnProperty;

/**
 * Custom host Intl provider callback.
 * Return `"S:<payload>"` on success, `"U"` for `undefined`, `"E:<message>"` on error,
 * or `""` to fall back to the pure-MoonBit implementation.
 */
export type IntlProvider = (
  op: string,
  locale: string,
  optionsJson: string,
  value: string,
) => string;

interface ParsedDateInfo {
  date: Date;
  plain: boolean;
  zone: string | null;
}

type IntlOpts = Record<string, unknown>;

type IntlOpHandler = (
  loc: string | undefined,
  opts: IntlOpts,
  value: string,
  defaultTimeZone: string,
  maxArrayLen: number,
) => string;

type IntlCtorLike = new (
  locale?: string,
  options?: IntlOpts,
) => { resolvedOptions(): unknown };

export function safeErrorMessage(err: unknown): string {
  try {
    if (err instanceof Error) {
      const msg = err.message;
      if (typeof msg === "string") return msg;
    }
    if (typeof err === "string") return err;
    return String(err);
  } catch {
    return "Host error";
  }
}

function parseDateOrPlainIso(value: string): ParsedDateInfo {
  let zone: string | null = null;
  const bracketIdx = value.indexOf("[");
  if (bracketIdx >= 0) {
    const closeIdx = value.indexOf("]", bracketIdx + 1);
    if (closeIdx > bracketIdx + 1) {
      const tag = value.slice(bracketIdx + 1, closeIdx);
      if (!tag.includes("=")) zone = tag;
    }
  }
  const core = bracketIdx >= 0 ? value.slice(0, bracketIdx) : value;
  // PlainTime: "12:34" or "12:34:56.789"
  if (/^\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?$/.test(core)) {
    return { date: new Date(`1970-01-01T${core}Z`), plain: true, zone };
  }
  // PlainMonthDay: "01-15" or "--01-15"
  const md = core.match(/^(?:--)?(\d{2}-\d{2})$/);
  if (md) {
    return { date: new Date(`1972-${md[1]}T00:00:00Z`), plain: true, zone };
  }
  // PlainYearMonth: "2026-01" or extended "+010000-01"
  if (/^(?:\d{4}|[+-]\d{6})-\d{2}$/.test(core)) {
    return { date: new Date(`${core}-01T00:00:00Z`), plain: true, zone };
  }
  // Offset-free PlainDate / PlainDateTime (4-digit or signed 6-digit extended year):
  // parse in UTC so host TZ never shifts wall clock.
  const hasOffset = /[zZ]$|[+-]\d\d:\d\d$/.test(core);
  if (
    /^(?:\d{4}|[+-]\d{6})-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?)?$/.test(
      core,
    ) &&
    !hasOffset
  ) {
    const iso =
      core.includes("T") || core.includes(" ")
        ? core.replace(" ", "T") + "Z"
        : core + "T00:00:00Z";
    return { date: new Date(iso), plain: true, zone };
  }
  return { date: new Date(core), plain: false, zone };
}

function hasAnyDateTimeComponent(opts: IntlOpts): boolean {
  return (
    opts.dateStyle !== undefined ||
    opts.timeStyle !== undefined ||
    opts.weekday !== undefined ||
    opts.era !== undefined ||
    opts.year !== undefined ||
    opts.month !== undefined ||
    opts.day !== undefined ||
    opts.dayPeriod !== undefined ||
    opts.hour !== undefined ||
    opts.minute !== undefined ||
    opts.second !== undefined ||
    opts.fractionalSecondDigits !== undefined
  );
}

function dateOptsFor(
  opts: IntlOpts,
  defaultTimeZone: string,
  forceUtc = false,
): Intl.DateTimeFormatOptions {
  if (forceUtc) return { ...opts, timeZone: "UTC" } as Intl.DateTimeFormatOptions;
  return (
    opts.timeZone === undefined ? { ...opts, timeZone: defaultTimeZone } : opts
  ) as Intl.DateTimeFormatOptions;
}

function temporalDateTimeOpts(
  opts: IntlOpts,
  defaultTimeZone: string,
  forceUtc = false,
): Intl.DateTimeFormatOptions {
  const withDefaults: IntlOpts = hasAnyDateTimeComponent(opts)
    ? opts
    : {
        ...opts,
        year: "numeric",
        month: "numeric",
        day: "numeric",
        hour: "numeric",
        minute: "2-digit",
        second: "2-digit",
      };
  return dateOptsFor(withDefaults, defaultTimeZone, forceUtc);
}

function parseIntlNumeric(value: string): number | bigint | string {
  const trimmed = value.trim();
  if (trimmed === "-0") return -0;
  if (/^[+-]?\d+$/.test(trimmed)) {
    const n = Number(trimmed);
    return Number.isSafeInteger(n) ? n : BigInt(trimmed);
  }
  return trimmed;
}

function parseNumberForToLocaleString(value: string): number {
  if (value.trim() === "-0") return -0;
  return Number(value);
}

interface ExtendedIntl {
  DurationFormat?: new (
    locale?: string,
    options?: IntlOpts,
  ) => {
    format(input: unknown): string;
    formatToParts(input: unknown): unknown[];
    resolvedOptions(): unknown;
  };
  supportedValuesOf?: (key: string) => string[];
}

const INTL_EXT = Intl as unknown as ExtendedIntl;

const INTL_CTORS: Readonly<Record<string, () => IntlCtorLike | null>> =
  Object.freeze({
    NumberFormat: () => Intl.NumberFormat as unknown as IntlCtorLike,
    DateTimeFormat: () => Intl.DateTimeFormat as unknown as IntlCtorLike,
    Collator: () => Intl.Collator as unknown as IntlCtorLike,
    PluralRules: () => Intl.PluralRules as unknown as IntlCtorLike,
    ListFormat: () => Intl.ListFormat as unknown as IntlCtorLike,
    RelativeTimeFormat: () => Intl.RelativeTimeFormat as unknown as IntlCtorLike,
    DisplayNames: () => Intl.DisplayNames as unknown as IntlCtorLike,
    Segmenter: () => Intl.Segmenter as unknown as IntlCtorLike,
    DurationFormat: () =>
      typeof INTL_EXT.DurationFormat === "function"
        ? (INTL_EXT.DurationFormat as unknown as IntlCtorLike)
        : null,
  });

const INTL_OPS: Readonly<Record<string, IntlOpHandler>> = Object.freeze({
  "NumberFormat.format": (loc, opts, value) =>
    "S:" +
    new Intl.NumberFormat(loc, opts as Intl.NumberFormatOptions).format(
      parseIntlNumeric(value) as number,
    ),
  "NumberFormat.formatToParts": (loc, opts, value) =>
    "S:" +
    JSON.stringify(
      new Intl.NumberFormat(
        loc,
        opts as Intl.NumberFormatOptions,
      ).formatToParts(parseIntlNumeric(value) as number),
    ),
  "NumberFormat.formatRange": (loc, opts, value) => {
    const [a, b] = JSON.parse(value) as [string, string];
    return (
      "S:" +
      new Intl.NumberFormat(loc, opts as Intl.NumberFormatOptions).formatRange(
        parseIntlNumeric(String(a)) as number,
        parseIntlNumeric(String(b)) as number,
      )
    );
  },
  "NumberFormat.formatRangeToParts": (loc, opts, value) => {
    const [a, b] = JSON.parse(value) as [string, string];
    return (
      "S:" +
      JSON.stringify(
        new Intl.NumberFormat(
          loc,
          opts as Intl.NumberFormatOptions,
        ).formatRangeToParts(
          parseIntlNumeric(String(a)) as number,
          parseIntlNumeric(String(b)) as number,
        ),
      )
    );
  },
  "DateTimeFormat.format": (loc, opts, value, tz) => {
    const p = parseDateOrPlainIso(value);
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(opts, tz, p.plain)).format(p.date)
    );
  },
  "DateTimeFormat.formatToParts": (loc, opts, value, tz) => {
    const p = parseDateOrPlainIso(value);
    return (
      "S:" +
      JSON.stringify(
        new Intl.DateTimeFormat(
          loc,
          dateOptsFor(opts, tz, p.plain),
        ).formatToParts(p.date),
      )
    );
  },
  "DateTimeFormat.formatRange": (loc, opts, value, tz) => {
    const [a, b] = JSON.parse(value) as [string, string];
    const pa = parseDateOrPlainIso(String(a));
    const pb = parseDateOrPlainIso(String(b));
    return (
      "S:" +
      new Intl.DateTimeFormat(
        loc,
        dateOptsFor(opts, tz, pa.plain && pb.plain),
      ).formatRange(pa.date, pb.date)
    );
  },
  "DateTimeFormat.formatRangeToParts": (loc, opts, value, tz) => {
    const [a, b] = JSON.parse(value) as [string, string];
    const pa = parseDateOrPlainIso(String(a));
    const pb = parseDateOrPlainIso(String(b));
    return (
      "S:" +
      JSON.stringify(
        new Intl.DateTimeFormat(
          loc,
          dateOptsFor(opts, tz, pa.plain && pb.plain),
        ).formatRangeToParts(pa.date, pb.date),
      )
    );
  },
  "Date.toLocaleString": (loc, opts, value, tz) =>
    "S:" + parseDateOrPlainIso(value).date.toLocaleString(loc, dateOptsFor(opts, tz)),
  "Date.toLocaleDateString": (loc, opts, value, tz) =>
    "S:" +
    parseDateOrPlainIso(value).date.toLocaleDateString(loc, dateOptsFor(opts, tz)),
  "Date.toLocaleTimeString": (loc, opts, value, tz) =>
    "S:" +
    parseDateOrPlainIso(value).date.toLocaleTimeString(loc, dateOptsFor(opts, tz)),
  "Temporal.toLocaleString": (loc, opts, value, tz) => {
    const p = parseDateOrPlainIso(value);
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(opts, tz, p.plain)).format(p.date)
    );
  },
  "Temporal.Instant.toLocaleString": (loc, opts, value, tz) =>
    "S:" +
    new Intl.DateTimeFormat(loc, temporalDateTimeOpts(opts, tz, false)).format(
      parseDateOrPlainIso(value).date,
    ),
  "Temporal.ZonedDateTime.toLocaleString": (loc, opts, value, tz) => {
    const p = parseDateOrPlainIso(value);
    const zdtZone = p.zone ?? tz;
    const baseOpts: IntlOpts = hasAnyDateTimeComponent(opts)
      ? opts
      : {
          ...opts,
          year: "numeric",
          month: "numeric",
          day: "numeric",
          hour: "numeric",
          minute: "2-digit",
          second: "2-digit",
          timeZoneName: opts.timeZoneName ?? "short",
        };
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(baseOpts, zdtZone, false)).format(
        p.date,
      )
    );
  },
  "Temporal.PlainDate.toLocaleString": (loc, opts, value) =>
    "S:" +
    new Intl.DateTimeFormat(loc, dateOptsFor(opts, "UTC", true)).format(
      parseDateOrPlainIso(value).date,
    ),
  "Temporal.PlainTime.toLocaleString": (loc, opts, value) => {
    const baseOpts: IntlOpts =
      opts.timeStyle === undefined &&
      opts.hour === undefined &&
      opts.minute === undefined &&
      opts.second === undefined
        ? { ...opts, hour: "numeric", minute: "2-digit", second: "2-digit" }
        : opts;
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(baseOpts, "UTC", true)).format(
        parseDateOrPlainIso(value).date,
      )
    );
  },
  "Temporal.PlainDateTime.toLocaleString": (loc, opts, value) =>
    "S:" +
    new Intl.DateTimeFormat(loc, temporalDateTimeOpts(opts, "UTC", true)).format(
      parseDateOrPlainIso(value).date,
    ),
  "Temporal.PlainYearMonth.toLocaleString": (loc, opts, value) => {
    const baseOpts: IntlOpts =
      opts.dateStyle === undefined &&
      opts.year === undefined &&
      opts.month === undefined
        ? { ...opts, year: "numeric", month: "numeric" }
        : opts;
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(baseOpts, "UTC", true)).format(
        parseDateOrPlainIso(value).date,
      )
    );
  },
  "Temporal.PlainMonthDay.toLocaleString": (loc, opts, value) => {
    const baseOpts: IntlOpts =
      opts.dateStyle === undefined &&
      opts.month === undefined &&
      opts.day === undefined
        ? { ...opts, month: "numeric", day: "numeric" }
        : opts;
    return (
      "S:" +
      new Intl.DateTimeFormat(loc, dateOptsFor(baseOpts, "UTC", true)).format(
        parseDateOrPlainIso(value).date,
      )
    );
  },
  "Collator.compare": (loc, opts, value) => {
    const [a, b] = JSON.parse(value) as [string, string];
    return (
      "S:" +
      String(
        new Intl.Collator(loc, opts as Intl.CollatorOptions).compare(a, b),
      )
    );
  },
  "String.localeCompare": (loc, opts, value) => {
    const [a, b] = JSON.parse(value) as [string, string];
    return (
      "S:" +
      String(
        new Intl.Collator(loc, opts as Intl.CollatorOptions).compare(a, b),
      )
    );
  },
  "PluralRules.select": (loc, opts, value) =>
    "S:" +
    new Intl.PluralRules(loc, opts as Intl.PluralRulesOptions).select(
      Number(value),
    ),
  "PluralRules.selectRange": (loc, opts, value) => {
    const [a, b] = JSON.parse(value) as [number, number];
    const pr = new Intl.PluralRules(
      loc,
      opts as Intl.PluralRulesOptions,
    ) as Intl.PluralRules & {
      selectRange(start: number, end: number): Intl.LDMLPluralRule;
    };
    return "S:" + pr.selectRange(Number(a), Number(b));
  },
  "ListFormat.format": (loc, opts, value) =>
    "S:" +
    new Intl.ListFormat(loc, opts as Intl.ListFormatOptions).format(
      JSON.parse(value) as Iterable<string>,
    ),
  "ListFormat.formatToParts": (loc, opts, value) =>
    "S:" +
    JSON.stringify(
      new Intl.ListFormat(loc, opts as Intl.ListFormatOptions).formatToParts(
        JSON.parse(value) as Iterable<string>,
      ),
    ),
  "RelativeTimeFormat.format": (loc, opts, value) => {
    const [n, unit] = JSON.parse(value) as [number, Intl.RelativeTimeFormatUnit];
    return (
      "S:" +
      new Intl.RelativeTimeFormat(
        loc,
        opts as Intl.RelativeTimeFormatOptions,
      ).format(Number(n), unit)
    );
  },
  "RelativeTimeFormat.formatToParts": (loc, opts, value) => {
    const [n, unit] = JSON.parse(value) as [number, Intl.RelativeTimeFormatUnit];
    return (
      "S:" +
      JSON.stringify(
        new Intl.RelativeTimeFormat(
          loc,
          opts as Intl.RelativeTimeFormatOptions,
        ).formatToParts(Number(n), unit),
      )
    );
  },
  "DisplayNames.of": (loc, opts, value) => {
    const out = new Intl.DisplayNames(
      loc,
      opts as unknown as Intl.DisplayNamesOptions,
    ).of(value);
    return out === undefined ? "U" : "S:" + out;
  },
  "DurationFormat.format": (loc, opts, value) => {
    if (typeof INTL_EXT.DurationFormat !== "function") return "";
    return (
      "S:" + new INTL_EXT.DurationFormat(loc, opts).format(JSON.parse(value))
    );
  },
  "DurationFormat.formatToParts": (loc, opts, value) => {
    if (typeof INTL_EXT.DurationFormat !== "function") return "";
    return (
      "S:" +
      JSON.stringify(
        new INTL_EXT.DurationFormat(loc, opts).formatToParts(JSON.parse(value)),
      )
    );
  },
  "Segmenter.segment": (loc, opts, value, _defaultTz, maxArrayLen) => {
    const cap =
      Number.isInteger(maxArrayLen) && maxArrayLen >= 0
        ? maxArrayLen
        : 16 * 1024 * 1024;
    const segs: number[] = [];
    for (const seg of new Intl.Segmenter(
      loc,
      opts as Intl.SegmenterOptions,
    ).segment(value)) {
      if (segs.length >= cap) {
        return "E:Array length exceeds sandbox limit";
      }
      segs.push((seg.index + seg.segment.length) * 2 + (seg.isWordLike ? 1 : 0));
    }
    return "S:" + JSON.stringify(segs);
  },
  "Locale.maximize": (loc) =>
    "S:" + new Intl.Locale(loc ?? "und").maximize().toString(),
  "Locale.minimize": (loc) =>
    "S:" + new Intl.Locale(loc ?? "und").minimize().toString(),
  "Number.toLocaleString": (loc, opts, value) =>
    "S:" +
    new Intl.NumberFormat(loc, opts as Intl.NumberFormatOptions).format(
      parseNumberForToLocaleString(value),
    ),
  "BigInt.toLocaleString": (loc, opts, value) =>
    "S:" +
    BigInt(value).toLocaleString(
      loc,
      opts as unknown as BigIntToLocaleStringOptions,
    ),
  "Intl.getCanonicalLocales": (loc, _opts, value) => {
    const input: string[] = value
      ? (JSON.parse(value) as string[])
      : loc
        ? [loc]
        : [];
    return "S:" + JSON.stringify(Intl.getCanonicalLocales(input));
  },
  "Intl.supportedValuesOf": (_loc, _opts, value) => {
    if (typeof INTL_EXT.supportedValuesOf !== "function") return "";
    return "S:" + JSON.stringify(INTL_EXT.supportedValuesOf(value));
  },
  "Intl.canonicalTimeZone": (_loc, _opts, value) => {
    const resolved = new Intl.DateTimeFormat("en-US", {
      timeZone: value,
    }).resolvedOptions().timeZone;
    return resolved ? "S:" + resolved : "";
  },
  "String.toLocaleLowerCase": (loc, _opts, value) =>
    "S:" + value.toLocaleLowerCase(loc),
  "String.toLocaleUpperCase": (loc, _opts, value) =>
    "S:" + value.toLocaleUpperCase(loc),
});

/**
 * Delegate MoonJS's `JsHostBridge::intl_call` straight to the host runtime's `Intl.*`.
 * Defaults date formatting to explicit UTC unless `defaultTimeZone` or `options.timeZone`
 * is specified, preventing unintended leakage of the host machine's local time zone.
 */
export function hostV8IntlCall(
  op: string,
  locale: string,
  optionsJson: string,
  value: string,
  defaultTimeZone = "UTC",
  maxArrayLen = 16 * 1024 * 1024,
): string {
  const isResolved = typeof op === "string" && op.endsWith(".resolvedOptions");
  const handler = HAS_OWN.call(INTL_OPS, op) ? INTL_OPS[op] : undefined;
  if (!handler && !isResolved) return "";
  try {
    const opts = (optionsJson ? JSON.parse(optionsJson) : {}) as IntlOpts;
    const loc = locale || undefined;
    if (isResolved) {
      const clsName = op.slice(0, -".resolvedOptions".length);
      if (!HAS_OWN.call(INTL_CTORS, clsName)) return "";
      const ctorGetter = INTL_CTORS[clsName];
      const Ctor = ctorGetter ? ctorGetter() : null;
      if (!Ctor) return "";
      const effOpts: IntlOpts =
        clsName === "DateTimeFormat"
          ? (dateOptsFor(opts, defaultTimeZone) as unknown as IntlOpts)
          : opts;
      return "S:" + JSON.stringify(new Ctor(loc, effOpts).resolvedOptions());
    }
    return handler!(loc, opts, value, defaultTimeZone, maxArrayLen);
  } catch (e) {
    const prefix = e instanceof TypeError ? "TypeError:" : "";
    return "E:" + prefix + safeErrorMessage(e);
  }
}
