#ifndef ARCHIVE_BRIDGE_H
#define ARCHIVE_BRIDGE_H
#include <stdint.h>
#include <stddef.h>
// Public libarchive ABI, provided by macOS. No extraction to the filesystem.
struct archive;
struct archive_entry;
struct archive *archive_read_new(void);
int archive_read_support_format_zip_streamable(struct archive *);
int archive_read_support_filter_all(struct archive *);
int archive_read_open_filename(struct archive *, const char *, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
const char *archive_entry_pathname(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
unsigned short archive_entry_filetype(struct archive_entry *);
long archive_read_data(struct archive *, void *, size_t);
int archive_read_data_skip(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
#endif
