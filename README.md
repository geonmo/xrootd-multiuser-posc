# xrootd-multiuser-posc

`libXrdMultiuserPosc` is an XRootD OSS plugin that emulates POSC
(persist-on-successful-close) for servers running
[xrootd-multiuser](https://github.com/opensciencegrid/xrootd-multiuser), which
disables XRootD's own POSC (see opensciencegrid/xrootd-multiuser#74).

New files are created as `<dir>/.<name>.mu-part.<16 hex>` and renamed to the
final name when the upload completes.  Incomplete uploads (size differs from
`oss.asize`, close failed) are removed.  Uploads interrupted by a server stop
are journaled and removed, as their owner, at the next startup.

## Configuration

Load it **before** (i.e. below) the multiuser plugin:

```
ofs.osslib ++ libXrdMultiuserPosc.so
ofs.osslib ++ libXrdMultiuser.so

multiuser.posc.enable on                            # default off; follows "ofs.persist auto" if unset
multiuser.posc.journal /var/spool/xrootd/posc-journal   # mode 1733, owned by the daemon
multiuser.posc.trace info                           # all|debug|info|none
multiuser.posc.fsync on                             # default on; flush before publishing
```

The server refuses to start if no `libXrdMultiuser` line follows this
plugin's `ofs.osslib` line (missing, or listed in the wrong order), and if
POSC is enabled and the journal directory is
missing, not creatable, or not mode 1733 and owned by the daemon.  If a
journal entry cannot be written at run time, that one file is written in
place (without POSC) and an error is logged.

Before a completed POSC upload (a create with O_TRUNC that got a temporary
file) is renamed to its final name, the plugin calls fsync(2) on it
(`multiuser.posc.fsync`, default on).  close(2) does not wait for
write-back, so on a network file system the data can still be lost after a
successful close (on Lustre, a client eviction discards dirty pages and logs
`dirty page discard`), while the checksum computed on write already claims
the file is complete.  If the flush fails, the upload is removed and the
close reports the error, so the client retries.  This includes storage that
cannot flush at all (an OSS below that does not implement Fsync, a mount
whose fsync returns EINVAL/EOPNOTSUPP): every upload fails there, so set
`multiuser.posc.fsync off` on such storage.  After the rename the directory
holding the final name is flushed too (opened with the uploading user's IDs,
which therefore need read permission on it).  If that fails, the file stays
under its final name but the close reports the error, so the client retries.
Writes that do not go through POSC (no O_TRUNC, POSC disabled, xroot TPC)
are not flushed by this setting.

On SIGTERM (`systemctl stop/restart`) the plugin closes every file it has
open, uploads and reads alike, with the IDs the file was opened with, and
then lets the process terminate.  xrootd installs no SIGTERM handler; without
this the kernel closes the files as the daemon at exit, which shared file
systems that check the closing user can reject (Lustre logs
`mdc close failed: rc = -13`), leaving open handles on the metadata server.

Notes:
* Close/rename/remove run with the IDs the file was opened with.  With an
  xrootd-multiuser that closes as the daemon (stock OSG builds, KISTI builds
  before 2.2.1-1.1.2) the plugin switches IDs itself and logs a warning once.
* Uploads without `oss.asize` (chunked HTTP PUT, xrdcp from a pipe) are
  published on close as before; only a server stop is covered for them.
* xroot third-party copies (`tpc.key`) are written in place.
* While an upload is in flight its data lives in a hidden file named
  `.<name>.mu-part.<16 hex>` in the same directory.  Anything that scans the
  namespace (backups, accounting, external checksum or migration tools) will
  see these files; they can be recognised by the `.mu-part.` marker, and their
  content is incomplete until they are renamed.

## License

Apache License 2.0 (see `LICENSE`), the same as xrootd-multiuser, from which
the CMake modules and parts of the logic are taken.
