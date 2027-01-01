package studio

import (
	"context"
	"strings"
	"testing"
)

func TestSourceBoundaries(t *testing.T) {
	for _, name := range []string{"../x.go", ".env", "a/.env.local", "x/../../y.py", "/read.go", "x.py/../g.md", "secret.json", "a\\b.go", "ssh.pem", "user/credentials.json"} {
		if ValidateFiles(map[string]string{name: "hello"}) == nil {
			t.Error(name)
		}
	}
	if ValidateFiles(map[string]string{"a.js": "const TOKEN='sk-" + strings.Repeat("0", 32) + "'"}) == nil {
		t.Fatal("missed credential")
	}
}
func TestWASIRehearsal(t *testing.T) {
	files := map[string]string{
		"calc.go": "package calc\nfunc Sum(a,b int)int{return a+b}\n",
		"calc_test.go": `package calc
 import ("os";"testing")
 func TestAddition(t *testing.T){ if Sum(3,5)!=8{t.Error("arithmetic")} }
 func TestNoMounts(t *testing.T){
   if _,e:=os.ReadFile("/etc/hosts");e==nil{t.Error("host files accessible")}
   if len(os.Environ())!=0{t.Error("inherited host environment")}
   if e:=os.WriteFile("side-effect",[]byte("bad"),0600);e==nil{t.Error("write unexpectedly permitted")}
 }`,
	}
	output, err := wasmTests(context.Background(), t.TempDir(), files)
	t.Log(output)
	if err != nil || !strings.Contains(output, "PASS: TestNoMounts") {
		t.Fatal("sandbox", err)
	}
	files["calc.go"] = "package calc\nfunc Sum(a,b int)int{return a-b}\n"
	output, err = wasmTests(context.Background(), t.TempDir(), files)
	t.Log(output)
	if err == nil || !strings.Contains(output, "FAIL: TestAddition") {
		t.Fatal("bad result escaped test")
	}
}
