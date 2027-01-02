//go:build darwin || linux

package studio

import "golang.org/x/sys/unix"

func freeBytes(dir string) int64 {
	var info unix.Statfs_t
	if unix.Statfs(dir, &info) != nil {
		return 0
	}
	return int64(info.Bavail) * int64(info.Bsize)
}
