//go:build !darwin && !linux

package studio

func freeBytes(string) int64 { return 0 }
