//! macOS's HTTP: the system's libcurl, used as on Linux, which checks certificates against the system's trust settings.
const http_client = @import("../linux/http_client.zig");

pub const Transport = http_client.Transport;
pub const startProcess = http_client.startProcess;
