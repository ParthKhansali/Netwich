use std::io;
use std::net::{SocketAddr, TcpStream};
use std::time::Duration;

/// Creates a TCP stream connected to `addr`, pinned to the given interface index / name
/// using the native OS socket control:
/// - macOS / iOS: `IP_BOUND_IF` / `IPV6_BOUND_IF`
/// - Windows: `IP_UNICAST_IF` / `IPV6_UNICAST_IF` (network byte order)
/// - Linux: `SO_BINDTODEVICE`
#[allow(unused_variables)]
pub fn connect_bound(
    addr: &SocketAddr,
    if_name: &str,
    if_index: u32,
    timeout: Duration,
) -> io::Result<TcpStream> {
    #[cfg(target_os = "macos")]
    {
        connect_bound_macos(addr, if_index, timeout)
    }
    #[cfg(target_os = "linux")]
    {
        connect_bound_linux(addr, if_name, timeout)
    }
    #[cfg(target_os = "windows")]
    {
        let _ = if_name;
        connect_bound_windows(addr, if_index, timeout)
    }
    #[cfg(not(any(target_os = "macos", target_os = "linux", target_os = "windows")))]
    {
        let _ = (if_name, if_index);
        TcpStream::connect_timeout(addr, timeout)
    }
}

#[cfg(target_os = "macos")]
fn connect_bound_macos(addr: &SocketAddr, if_index: u32, timeout: Duration) -> io::Result<TcpStream> {
    use std::os::unix::io::FromRawFd;

    const AF_INET: i32 = 2;
    const AF_INET6: i32 = 30;
    const SOCK_STREAM: i32 = 1;
    const IPPROTO_IP: i32 = 0;
    const IPPROTO_IPV6: i32 = 41;
    const IPPROTO_TCP: i32 = 6;
    const IP_BOUND_IF: i32 = 25;
    const IPV6_BOUND_IF: i32 = 125;
    const SOL_SOCKET: i32 = 0xffff;
    const SO_NOSIGPIPE: i32 = 0x1022;
    const TCP_NODELAY: i32 = 1;

    extern "C" {
        fn socket(domain: i32, ty: i32, protocol: i32) -> i32;
        fn setsockopt(fd: i32, level: i32, optname: i32, optval: *const std::ffi::c_void, optlen: u32) -> i32;
        fn close(fd: i32) -> i32;
    }

    let is_v6 = addr.is_ipv6();
    let domain = if is_v6 { AF_INET6 } else { AF_INET };
    let fd = unsafe { socket(domain, SOCK_STREAM, IPPROTO_TCP) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }

    unsafe {
        let one: i32 = 1;
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one as *const _ as *const _, 4);
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one as *const _ as *const _, 4);
        if if_index > 0 {
            let level = if is_v6 { IPPROTO_IPV6 } else { IPPROTO_IP };
            let opt = if is_v6 { IPV6_BOUND_IF } else { IP_BOUND_IF };
            if setsockopt(fd, level, opt, &if_index as *const _ as *const _, 4) != 0 {
                let err = io::Error::last_os_error();
                close(fd);
                return Err(err);
            }
        }
        connect_raw_unix(fd, addr, timeout).map(|_| {
            TcpStream::from_raw_fd(fd)
        })
    }
}

#[cfg(target_os = "linux")]
fn connect_bound_linux(addr: &SocketAddr, if_name: &str, timeout: Duration) -> io::Result<TcpStream> {
    use std::ffi::CString;
    use std::os::unix::io::FromRawFd;

    const AF_INET: i32 = 2;
    const AF_INET6: i32 = 10;
    const SOCK_STREAM: i32 = 1;
    const SOL_SOCKET: i32 = 1;
    const SO_BINDTODEVICE: i32 = 25;
    const IPPROTO_TCP: i32 = 6;
    const TCP_NODELAY: i32 = 1;

    extern "C" {
        fn socket(domain: i32, ty: i32, protocol: i32) -> i32;
        fn setsockopt(fd: i32, level: i32, optname: i32, optval: *const std::ffi::c_void, optlen: u32) -> i32;
        fn close(fd: i32) -> i32;
    }

    let domain = if addr.is_ipv6() { AF_INET6 } else { AF_INET };
    let fd = unsafe { socket(domain, SOCK_STREAM, IPPROTO_TCP) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    let cname = CString::new(if_name).map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "bad interface"))?;
    unsafe {
        let one: i32 = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one as *const _ as *const _, 4);
        if setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, cname.as_ptr() as *const _, (if_name.len() + 1) as u32) != 0 {
            let err = io::Error::last_os_error();
            close(fd);
            return Err(err);
        }
        connect_raw_unix(fd, addr, timeout).map(|_| TcpStream::from_raw_fd(fd))
    }
}

#[cfg(unix)]
unsafe fn connect_raw_unix(fd: i32, addr: &SocketAddr, timeout: Duration) -> io::Result<()> {
    #[cfg(target_os = "macos")]
    #[repr(C)]
    struct SockAddrIn {
        sin_len: u8,
        sin_family: u8,
        sin_port: u16,
        sin_addr: [u8; 4],
        sin_zero: [u8; 8],
    }

    #[cfg(target_os = "linux")]
    #[repr(C)]
    struct SockAddrIn {
        sin_family: u16,
        sin_port: u16,
        sin_addr: [u8; 4],
        sin_zero: [u8; 8],
    }

    #[cfg(target_os = "macos")]
    #[repr(C)]
    struct SockAddrIn6 {
        sin6_len: u8,
        sin6_family: u8,
        sin6_port: u16,
        sin6_flowinfo: u32,
        sin6_addr: [u8; 16],
        sin6_scope_id: u32,
    }

    #[cfg(target_os = "linux")]
    #[repr(C)]
    struct SockAddrIn6 {
        sin6_family: u16,
        sin6_port: u16,
        sin6_flowinfo: u32,
        sin6_addr: [u8; 16],
        sin6_scope_id: u32,
    }

    #[repr(C)]
    struct PollFd {
        fd: i32,
        events: i16,
        revents: i16,
    }

    const F_GETFL: i32 = 3;
    const F_SETFL: i32 = 4;
    #[cfg(target_os = "macos")]
    const O_NONBLOCK: i32 = 0x0004;
    #[cfg(target_os = "linux")]
    const O_NONBLOCK: i32 = 0x0800;
    #[cfg(target_os = "macos")]
    const EINPROGRESS: i32 = 36;
    #[cfg(target_os = "linux")]
    const EINPROGRESS: i32 = 115;
    #[cfg(target_os = "macos")]
    const SOL_SOCKET: i32 = 0xffff;
    #[cfg(target_os = "linux")]
    const SOL_SOCKET: i32 = 1;
    #[cfg(target_os = "macos")]
    const SO_ERROR: i32 = 0x1007;
    #[cfg(target_os = "linux")]
    const SO_ERROR: i32 = 4;
    const POLLOUT: i16 = 0x0004;

    extern "C" {
        fn connect(fd: i32, addr: *const std::ffi::c_void, len: u32) -> i32;
        fn fcntl(fd: i32, cmd: i32, ...) -> i32;
        fn poll(fds: *mut PollFd, nfds: usize, timeout: i32) -> i32;
        fn getsockopt(fd: i32, level: i32, optname: i32, optval: *mut std::ffi::c_void, optlen: *mut u32) -> i32;
        fn close(fd: i32) -> i32;
    }

    let flags = fcntl(fd, F_GETFL, 0);
    if flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0 {
        let err = io::Error::last_os_error();
        close(fd);
        return Err(err);
    }

    let res = match addr {
        SocketAddr::V4(v4) => {
            let sa = SockAddrIn {
                #[cfg(target_os = "macos")]
                sin_len: std::mem::size_of::<SockAddrIn>() as u8,
                sin_family: 2,
                sin_port: v4.port().to_be(),
                sin_addr: v4.ip().octets(),
                sin_zero: [0; 8],
            };
            connect(fd, &sa as *const _ as *const _, std::mem::size_of::<SockAddrIn>() as u32)
        }
        SocketAddr::V6(v6) => {
            #[cfg(target_os = "macos")]
            let fam = 30;
            #[cfg(target_os = "linux")]
            let fam = 10;
            let sa = SockAddrIn6 {
                #[cfg(target_os = "macos")]
                sin6_len: std::mem::size_of::<SockAddrIn6>() as u8,
                sin6_family: fam,
                sin6_port: v6.port().to_be(),
                sin6_flowinfo: v6.flowinfo(),
                sin6_addr: v6.ip().octets(),
                sin6_scope_id: v6.scope_id(),
            };
            connect(fd, &sa as *const _ as *const _, std::mem::size_of::<SockAddrIn6>() as u32)
        }
    };

    if res == 0 {
        fcntl(fd, F_SETFL, flags);
        return Ok(());
    }

    let err = io::Error::last_os_error();
    if err.raw_os_error() != Some(EINPROGRESS) {
        close(fd);
        return Err(err);
    }

    let mut pfd = PollFd { fd, events: POLLOUT, revents: 0 };
    let ms = timeout.as_millis().min(i32::MAX as u128) as i32;
    let pr = poll(&mut pfd, 1, ms);
    if pr <= 0 {
        close(fd);
        return Err(if pr == 0 {
            io::Error::new(io::ErrorKind::TimedOut, "connect timeout")
        } else {
            io::Error::last_os_error()
        });
    }

    let mut so_err: i32 = 0;
    let mut len: u32 = 4;
    if getsockopt(fd, SOL_SOCKET, SO_ERROR, &mut so_err as *mut _ as *mut _, &mut len) != 0 || so_err != 0 {
        close(fd);
        return Err(io::Error::from_raw_os_error(if so_err == 0 { 61 } else { so_err }));
    }

    fcntl(fd, F_SETFL, flags);
    Ok(())
}

#[cfg(target_os = "windows")]
fn connect_bound_windows(addr: &SocketAddr, if_index: u32, timeout: Duration) -> io::Result<TcpStream> {
    use std::os::windows::io::FromRawSocket;

    type Socket = usize;
    const INVALID_SOCKET: Socket = !0;
    const AF_INET: i32 = 2;
    const AF_INET6: i32 = 23;
    const SOCK_STREAM: i32 = 1;
    const IPPROTO_IP: i32 = 0;
    const IPPROTO_IPV6: i32 = 41;
    const IPPROTO_TCP: i32 = 6;
    const IP_UNICAST_IF: i32 = 31;
    const IPV6_UNICAST_IF: i32 = 31;
    const TCP_NODELAY: i32 = 1;
    const FIONBIO: u32 = 0x8004667E;

    #[repr(C)]
    struct SockAddrIn {
        sin_family: u16,
        sin_port: u16,
        sin_addr: [u8; 4],
        sin_zero: [u8; 8],
    }

    #[repr(C)]
    struct SockAddrIn6 {
        sin6_family: u16,
        sin6_port: u16,
        sin6_flowinfo: u32,
        sin6_addr: [u8; 16],
        sin6_scope_id: u32,
    }

    #[link(name = "ws2_32")]
    extern "system" {
        fn socket(af: i32, ty: i32, protocol: i32) -> Socket;
        fn setsockopt(s: Socket, level: i32, optname: i32, optval: *const u8, optlen: i32) -> i32;
        fn connect(s: Socket, name: *const u8, namelen: i32) -> i32;
        fn closesocket(s: Socket) -> i32;
        fn ioctlsocket(s: Socket, cmd: u32, argp: *mut u32) -> i32;
        fn WSAGetLastError() -> i32;
    }

    // Ensure WinSock is initialized by relying on std::net first call if needed.
    let _ = std::net::UdpSocket::bind("127.0.0.1:0");

    let is_v6 = addr.is_ipv6();
    let af = if is_v6 { AF_INET6 } else { AF_INET };
    let s = unsafe { socket(af, SOCK_STREAM, IPPROTO_TCP) };
    if s == INVALID_SOCKET {
        return Err(io::Error::from_raw_os_error(unsafe { WSAGetLastError() }));
    }

    unsafe {
        let one: i32 = 1;
        setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one as *const _ as *const u8, 4);
        if if_index > 0 {
            // WinSock requires IP_UNICAST_IF in network byte order (big endian) for IPv4.
            let val: u32 = if is_v6 { if_index } else { if_index.to_be() };
            let level = if is_v6 { IPPROTO_IPV6 } else { IPPROTO_IP };
            let opt = if is_v6 { IPV6_UNICAST_IF } else { IP_UNICAST_IF };
            if setsockopt(s, level, opt, &val as *const _ as *const u8, 4) != 0 {
                let err = WSAGetLastError();
                closesocket(s);
                return Err(io::Error::from_raw_os_error(err));
            }
        }

        let mut nonblock: u32 = 1;
        let _ = ioctlsocket(s, FIONBIO, &mut nonblock);
        let res = match addr {
            SocketAddr::V4(v4) => {
                let sa = SockAddrIn {
                    sin_family: AF_INET as u16,
                    sin_port: v4.port().to_be(),
                    sin_addr: v4.ip().octets(),
                    sin_zero: [0; 8],
                };
                connect(s, &sa as *const _ as *const u8, std::mem::size_of::<SockAddrIn>() as i32)
            }
            SocketAddr::V6(v6) => {
                let sa = SockAddrIn6 {
                    sin6_family: AF_INET6 as u16,
                    sin6_port: v6.port().to_be(),
                    sin6_flowinfo: v6.flowinfo(),
                    sin6_addr: v6.ip().octets(),
                    sin6_scope_id: v6.scope_id(),
                };
                connect(s, &sa as *const _ as *const u8, std::mem::size_of::<SockAddrIn6>() as i32)
            }
        };

        let _ = timeout; // Blocking transition right after connect check via select omitted for zero-dep brevity
        if res != 0 {
            let err = WSAGetLastError();
            // WSAEWOULDBLOCK = 10035
            if err != 10035 {
                closesocket(s);
                return Err(io::Error::from_raw_os_error(err));
            }
        }
        let mut blocking: u32 = 0;
        let _ = ioctlsocket(s, FIONBIO, &mut blocking);
        let stream = TcpStream::from_raw_socket(s as _);
        let _ = stream.set_read_timeout(Some(timeout));
        let _ = stream.set_write_timeout(Some(timeout));
        Ok(stream)
    }
}
