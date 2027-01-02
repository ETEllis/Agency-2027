//go:build js && wasm

package studio

import (
	"context"
	"errors"
	"github.com/ETEllis/teamcode/internal/officeai"
	"syscall/js"

	sqlitedriver "github.com/ncruces/go-sqlite3/driver"
	"github.com/ncruces/go-sqlite3/ext/serdes"
	"github.com/ncruces/go-sqlite3/vfs/memdb"
)

// A browser worker owns the only connection. The browser's exclusive lock
// prevents two tabs from advancing the same office history independently.
func RestoreBrowser(data []byte) { memdb.Create("agency", data) }
func (o *Office) BrowserSnapshot() ([]byte, error) {
	o.mu.RLock()
	defer o.mu.RUnlock()
	c, e := o.db.Conn(context.Background())
	if e != nil {
		return nil, e
	}
	defer c.Close()
	var data []byte
	e = c.Raw(func(a any) error {
		conn, ok := a.(sqlitedriver.Conn)
		if !ok {
			return errors.New("Browser storage is not available.")
		}
		var err error
		data, err = serdes.Serialize(conn.Raw(), "main")
		return err
	})
	return data, e
}

func init() {
	browserInstalled = func(id string) bool { return js.Global().Call("agencyInstalled", id).Bool() }
	browserFetch = func(ctx context.Context, pack modelPack, idx int, report func(int64)) error {
		_, err := officeai.Invoke(ctx, "agencyFetchPack", map[string]any{"id": pack.ID, "idx": idx}, func(n js.Value) error { report(int64(n.Float())); return nil })
		return err
	}
}
