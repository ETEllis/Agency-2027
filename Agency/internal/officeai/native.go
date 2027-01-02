//go:build agencyllama && cgo

package officeai

/*
#include "runtime.h"
*/
import "C"
import (
	"context"
	"errors"
	"runtime"
	"runtime/cgo"
	"strings"
	"unicode/utf8"
	"unsafe"
)

const Enabled = true

type nativeModel struct{ handle *C.office_engine }
type replyStream struct {
	pending []byte
	emit    func(string) error
	err     error
}

//export office_emit
func office_emit(handle C.uintptr_t, data *C.char, length C.int) C.int {
	s := cgo.Handle(handle).Value().(*replyStream)
	s.pending = append(s.pending, C.GoBytes(unsafe.Pointer(data), length)...)
	end := 0
	for end < len(s.pending) && utf8.FullRune(s.pending[end:]) {
		_, n := utf8.DecodeRune(s.pending[end:])
		end += n
	}
	if end > 0 {
		part := strings.ToValidUTF8(string(s.pending[:end]), "�")
		s.pending = s.pending[end:]
		if s.emit != nil {
			s.err = s.emit(part)
			if s.err != nil {
				return -1
			}
		}
	}
	return 0
}
func open(m Model) (Instance, error) {
	path := C.CString(m.Path)
	defer C.free(unsafe.Pointer(path))
	project := C.CString(m.Projector)
	defer C.free(unsafe.Pointer(project))
	p := C.office_model_open(path, project, C.int(m.Context), C.int(max(1, min(4, runtime.NumCPU()-1))))
	if p == nil {
		return nil, errors.New("This device could not load the selected model. Free some memory or choose a smaller one.")
	}
	return &nativeModel{p}, nil
}
func (n *nativeModel) Close() { C.office_model_close(n.handle); n.handle = nil }
func (n *nativeModel) call(ctx context.Context) (*C.office_call, func()) {
	c := C.office_create(n.handle)
	acknowledged := make(chan struct{})
	stop := context.AfterFunc(ctx, func() { C.office_cancel(c); close(acknowledged) })
	return c, func() {
		if !stop() {
			<-acknowledged
		}
		C.office_destroy(c)
	}
}
func (n *nativeModel) Run(ctx context.Context, prompt string, limit int, media []byte, emit func(string) error) (Usage, error) {
	c, end := n.call(ctx)
	defer end()
	if c == nil {
		return Usage{}, errors.New("Insufficient memory for local inference.")
	}
	input := C.CString(prompt)
	defer C.free(unsafe.Pointer(input))
	stream := &replyStream{emit: emit}
	handle := cgo.NewHandle(stream)
	defer handle.Delete()
	var data *C.uchar
	if len(media) > 0 {
		data = (*C.uchar)(unsafe.Pointer(&media[0]))
	}
	rule := C.CString(outputGrammar(ctx))
	defer C.free(unsafe.Pointer(rule))
	code := C.office_run(c, input, rule, C.int(limit), data, C.size_t(len(media)), C.uintptr_t(handle))
	u := Usage{int(C.office_input(c)), int(C.office_count(c))}
	if ctx.Err() != nil {
		return u, ctx.Err()
	}
	if stream.err != nil {
		return u, stream.err
	}
	switch code {
	case 0:
		return u, nil
	case -2:
		return u, errors.New("This request is too long for this model. Shorten the input or switch models.")
	case -3:
		return u, errors.New("This file could not be read by the selected model. Try a smaller photo or recording.")
	case -4:
		return u, errors.New("The local model reached its output limit. Continue with a shorter brief.")
	default:
		return u, errors.New("The local model stopped unexpectedly. Retry with a shorter brief.")
	}
}
func (n *nativeModel) Speak(ctx context.Context, prompt string) ([]byte, error) {
	c, end := n.call(ctx)
	defer end()
	if c == nil {
		return nil, errors.New("Insufficient memory for local speech.")
	}
	input := C.CString(prompt)
	defer C.free(unsafe.Pointer(input))
	var data *C.char
	var count C.size_t
	code := C.office_speak(c, input, &data, &count)
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if code != 0 || data == nil || count < 48 || count > 10<<20 {
		return nil, errors.New("The downloaded voice could not finish. Try a shorter sentence or use a system voice.")
	}
	return C.GoBytes(unsafe.Pointer(data), C.int(count)), nil
}
