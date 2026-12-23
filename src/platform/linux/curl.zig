//! The libcurl declarations the app uses, mirroring curl/curl.h for 64-bit Linux and macOS, where a C long is 64 bits.
pub const CURL = opaque {};
pub const CURLcode = c_int;

pub const struct_curl_slist = extern struct {
    data: ?[*:0]u8,
    next: ?*struct_curl_slist,
};

pub const CURLE_OK: CURLcode = 0;
pub const CURLE_OPERATION_TIMEDOUT: CURLcode = 28;
pub const CURL_GLOBAL_DEFAULT: c_long = 3;
pub const CURL_ERROR_SIZE = 256;

pub const CURLOPT_WRITEDATA: c_int = 10001;
pub const CURLOPT_URL: c_int = 10002;
pub const CURLOPT_ERRORBUFFER: c_int = 10010;
pub const CURLOPT_POSTFIELDS: c_int = 10015;
pub const CURLOPT_USERAGENT: c_int = 10018;
pub const CURLOPT_LOW_SPEED_LIMIT: c_int = 19;
pub const CURLOPT_LOW_SPEED_TIME: c_int = 20;
pub const CURLOPT_HTTPHEADER: c_int = 10023;
pub const CURLOPT_HEADERDATA: c_int = 10029;
pub const CURLOPT_CUSTOMREQUEST: c_int = 10036;
pub const CURLOPT_FOLLOWLOCATION: c_int = 52;
pub const CURLOPT_POSTFIELDSIZE: c_int = 60;
pub const CURLOPT_NOSIGNAL: c_int = 99;
pub const CURLOPT_CONNECTTIMEOUT_MS: c_int = 156;
pub const CURLOPT_PROTOCOLS: c_int = 181;
pub const CURLOPT_REDIR_PROTOCOLS: c_int = 182;
pub const CURLOPT_WRITEFUNCTION: c_int = 20011;
pub const CURLOPT_HEADERFUNCTION: c_int = 20079;

pub const CURLPROTO_HTTPS: c_long = 1 << 1;

pub const CURLINFO_EFFECTIVE_URL: c_int = 0x100000 + 1;
pub const CURLINFO_RESPONSE_CODE: c_int = 0x200000 + 2;

/// For CURLOPT_WRITEFUNCTION and CURLOPT_HEADERFUNCTION.
pub const curl_write_callback = *const fn (data: [*]const u8, size: usize, count: usize, context: *anyopaque) callconv(.c) usize;

pub extern "curl" fn curl_global_init(flags: c_long) CURLcode;
pub extern "curl" fn curl_easy_init() ?*CURL;
pub extern "curl" fn curl_easy_cleanup(handle: *CURL) void;
pub extern "curl" fn curl_easy_reset(handle: *CURL) void;
pub extern "curl" fn curl_easy_setopt(handle: *CURL, option: c_int, ...) CURLcode;
pub extern "curl" fn curl_easy_perform(handle: *CURL) CURLcode;
pub extern "curl" fn curl_easy_getinfo(handle: *CURL, info: c_int, ...) CURLcode;
pub extern "curl" fn curl_easy_strerror(code: CURLcode) [*:0]const u8;
pub extern "curl" fn curl_slist_append(list: ?*struct_curl_slist, text: [*:0]const u8) ?*struct_curl_slist;
pub extern "curl" fn curl_slist_free_all(list: ?*struct_curl_slist) void;
