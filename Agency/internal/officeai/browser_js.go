//go:build js && wasm

package officeai

import (
	"context"
	"errors"
	"syscall/js"
)

const Enabled = true

type browser struct{ id string }

func open(model Model) (Instance, error) { return &browser{model.Path}, nil }
func (b *browser) Close()                { js.Global().Call("agencyUnload", b.id) }

// Await a worker operation without blocking the browser event loop. Every
// cancellation first aborts the fetch or generation, then releases callbacks.
func Invoke(ctx context.Context, method string, params map[string]any, onEvent func(js.Value) error) (js.Value, error) {
	if ctx.Err() != nil {
		return js.Undefined(), ctx.Err()
	}
	type outcome struct {
		v   js.Value
		err error
	}
	done := make(chan outcome, 1)
	abort := js.Global().Get("AbortController").New()
	params["signal"] = abort.Get("signal")
	var emission error
	progress := js.FuncOf(func(_ js.Value, a []js.Value) any {
		if onEvent != nil && len(a) > 0 && emission == nil {
			emission = onEvent(a[0])
			if emission != nil {
				abort.Call("abort")
			}
		}
		return nil
	})
	defer progress.Release()
	params["report"] = progress
	ok := js.FuncOf(func(_ js.Value, a []js.Value) any { done <- outcome{a[0], nil}; return nil })
	defer ok.Release()
	bad := js.FuncOf(func(_ js.Value, a []js.Value) any {
		msg := "The local model stopped. Reopen this tab or choose a smaller model."
		if method == "agencyFetchPack" {
			msg = "Couldn’t download this model. Check storage and connection, then retry."
		}
		done <- outcome{js.Undefined(), errors.New(msg)}
		return nil
	})
	defer bad.Release()
	js.Global().Call(method, params).Call("then", ok).Call("catch", bad)
	select {
	case result := <-done:
		if emission != nil {
			return result.v, emission
		}
		return result.v, result.err
	case <-ctx.Done():
		abort.Call("abort")
		<-done
		return js.Undefined(), ctx.Err()
	}
}
func (b *browser) Run(ctx context.Context, input string, limit int, media []byte, emit func(string) error) (Usage, error) {
	args := map[string]any{"id": b.id, "input": input, "limit": limit, "grammar": outputGrammar(ctx)}
	if len(media) > 0 {
		file := js.Global().Get("Uint8Array").New(len(media))
		js.CopyBytesToJS(file, media)
		args["media"] = file
	}
	result, err := Invoke(ctx, "agencyInfer", args, func(delta js.Value) error {
		if emit != nil {
			return emit(delta.String())
		}
		return nil
	})
	if err != nil {
		return Usage{}, err
	}
	return Usage{Input: result.Get("input").Int(), Output: result.Get("output").Int()}, nil
}
func (b *browser) Speak(ctx context.Context, prompt string) ([]byte, error) {
	result, err := Invoke(ctx, "agencySpeak", map[string]any{"id": b.id, "input": prompt}, nil)
	if err != nil {
		return nil, err
	}
	output := make([]byte, result.Length())
	js.CopyBytesToGo(output, result)
	return output, nil
}
