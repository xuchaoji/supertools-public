import { absolute, validName } from './SftpBrowser';

function shellArg(text: string): string {
  return "'" + text.split("'").join("'\\''") + "'";
}

// Isolate tool output from the completion marker. Without the marker we must not publish any file.
export function archiveCommand(folder: string, name: string, temp: string, unpack: boolean): string {
  if (!folder || absolute(folder) !== folder || !validName(name) || absolute(temp) !== temp ||
    !/^\.sftp-(archive|gunzip)-[a-f0-9-]{36}\.(tar\.gz|tmp)$/.test(temp.slice(temp.lastIndexOf('/') + 1)) ||
    (temp.slice(0, temp.lastIndexOf('/')) || '/') !== folder) throw new Error('不安全的归档路径');
  const tool = unpack ? 'gzip -dc -- "$1"' : 'tar -czf - -- "$1"';
  // A fresh private output; Bash file-size resource units are 1024 bytes in its normal mode.
  // The byte count also enforces the cap on shells with other resource units.
  const script = 'set -C; umask 077; unset TAR_OPTIONS GZIP; cd -- "$2" || exit 91; ' +
    '(ulimit -f 524288 || exit 92; ' + tool + ') > "$3" || exit 93; ' +
    'n=$(wc -c < "$3") || exit 94; [ "$n" -le 536870912 ] || exit 95; printf SFTP_ARCHIVE_OK';
  return `bash --noprofile --norc -c ${shellArg(script)} sftp ${shellArg(name)} ${shellArg(folder)} ${shellArg(temp)}`;
}
