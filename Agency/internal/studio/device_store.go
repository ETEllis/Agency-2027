package studio

import (
	"crypto/aes"
	"crypto/cipher"
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
)

// A mobile app supplies a random master protected by Keychain or Android
// Keystore. The app-private directory contains only authenticated ciphertext.
type deviceStore struct {
	aead cipher.AEAD
	dir  string
}

func OpenDevice(dir, encodedKey string) (*Office, error) {
	raw, err := base64.StdEncoding.DecodeString(encodedKey)
	if err != nil || len(raw) != 32 {
		return nil, errors.New("device storage is locked")
	}
	block, err := aes.NewCipher(raw)
	clear(raw)
	if err != nil {
		return nil, err
	}
	box, err := cipher.NewGCMWithRandomNonce(block)
	if err != nil {
		return nil, err
	}
	office, err := Open(dir)
	if err != nil {
		return nil, err
	}
	office.vault = &deviceStore{aead: box, dir: filepath.Join(dir, "credentials")}
	return office, nil
}

func (s *deviceStore) path(name string) string { return filepath.Join(s.dir, digest([]byte(name))) }
func (s *deviceStore) get(name string) (string, error) {
	data, err := os.ReadFile(s.path(name))
	if err != nil {
		return "", err
	}
	plain, err := s.aead.Open(nil, nil, data, []byte(name))
	if err != nil {
		return "", err
	}
	defer clear(plain)
	return string(plain), nil
}
func (s *deviceStore) set(name, value string) error {
	if value == "" {
		err := os.Remove(s.path(name))
		if os.IsNotExist(err) {
			return nil
		}
		return err
	}
	if err := os.MkdirAll(s.dir, 0700); err != nil {
		return err
	}
	file, err := os.CreateTemp(s.dir, ".writing-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	data := s.aead.Seal(nil, nil, []byte(value), []byte(name))
	if _, err = file.Write(data); err == nil {
		err = file.Sync()
	}
	if e := file.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(file.Name(), s.path(name))
}

// OpenHost uses the service manager's read-only native credential path on
// dedicated headless systems. Mobile key material never crosses this boundary.
func OpenHost(dir string) (*Office, error) {
	root := os.Getenv("CREDENTIALS_DIRECTORY")
	if root == "" {
		return Open(dir)
	}
	if !filepath.IsAbs(root) {
		return nil, errors.New("invalid service credential directory")
	}
	name := filepath.Join(root, "office.key")
	info, err := os.Lstat(name)
	if err != nil || !info.Mode().IsRegular() || info.Size() != 32 || info.Mode().Perm()&0077 != 0 {
		return nil, errors.New("expected a private service credential")
	}
	key, err := os.ReadFile(name)
	if err != nil {
		return nil, errors.New("cannot read service credential")
	}
	defer clear(key)
	o, err := OpenDevice(dir, base64.StdEncoding.EncodeToString(key))
	if err == nil {
		o.headless = true
	}
	return o, err
}
