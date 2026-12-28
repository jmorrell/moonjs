// Temporal toLocaleString delegation to host_bridge.intl_call with ISO fallback.
// Ported from .upstream/blood-browser/pkg/engine/js/temporal_locale.blood.

///|
fn Runtime::tp_locale_string(
  self : Runtime,
  k : UInt32,
  v : Value,
  locales : Value,
  opts : Value,
) -> Value raise Throw {
  let tags = self.ic_locales(locales)
  let locale = if tags.length() > 0 { tags[0] } else { "en-US" }
  if opts.is_null() {
    raise self.type_error("Invalid options object")
  }
  // Normalize options ONCE so property getters are not invoked twice.
  let opts_json = self.ic_options_json(opts, 1U)
  if k == 1U && opts_json.contains("\"timeStyle\":") {
    raise self.type_error("Incompatible date/time style")
  }
  if k == 2U && opts_json.contains("\"dateStyle\":") {
    raise self.type_error("Incompatible date/time style")
  }
  let iso = self.tp_format(k, self.tp_load(v), val_undefined)
  let op_name = match k {
    0U => "Temporal.Instant.toLocaleString"
    1U => "Temporal.PlainDate.toLocaleString"
    2U => "Temporal.PlainTime.toLocaleString"
    3U => "Temporal.PlainDateTime.toLocaleString"
    4U => "Temporal.PlainYearMonth.toLocaleString"
    5U => "Temporal.PlainMonthDay.toLocaleString"
    _ => "Temporal.ZonedDateTime.toLocaleString"
  }
  match self.ic_host_str(op_name, locale, opts_json, iso) {
    Some(out) => out
    None => self.str(iso)
  }
}
