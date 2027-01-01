package xyz.etellis.agency.studio;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;

public final class OfficeClientCheck {
    static final String TEST_TOKEN = "unit-test-only-000000000000000000000";
    static int checks;
    interface Probe { void run() throws Exception; }
    static void reject(Probe p) throws Exception {
        checks++;
        try { p.run(); } catch(IOException expected) { return; }
        throw new AssertionError("Invalid address or identifier accepted");
    }
    static void check(boolean result, String label) {
        checks++;
        if(!result)throw new AssertionError(label);
    }
    public static void main(String[] args) throws Exception {
        for(String target : new String[]{"http://office.local:7463","https://user:private@office.local",
                "https://office.local/anything","https://office.local?q=1","file:///","https://test.invalid:65539"})
            reject(()->new OfficeClient(target,TEST_TOKEN,""));
        reject(()->new OfficeClient("http://localhost:7463",TEST_TOKEN,"a".repeat(64)));
        reject(()->new OfficeClient("https://office.local",TEST_TOKEN,"abc"));
        reject(()->new OfficeClient("https://office.local",TEST_TOKEN+"\nX-Header: false",""));
        reject(()->OfficeClient.component("../room"));
        check("summary.txt".equals(OfficeClient.component("summary.txt")),"File identifier");
        check("http://127.0.0.1:7463".equals(new OfficeClient("http://127.0.0.1:7463/",TEST_TOKEN,"").origin),"Loopback canonicalization");
        check("https://office.local".equals(new OfficeClient("https://office.local",TEST_TOKEN,"a".repeat(64)).origin),"Private HTTPS");
        System.out.println("Portable Java policy checks passed: "+checks);
        String url=System.getenv("AGENCY_TEST_ORIGIN"),file=System.getenv("AGENCY_TEST_TOKEN_FILE");
        if(url!=null&&file!=null){
            String pin=System.getenv("AGENCY_TEST_PIN");
            OfficeClient api=new OfficeClient(url,Files.readString(Paths.get(file)),pin==null?"":pin);
            String state=new String(api.raw("state",null,null),StandardCharsets.UTF_8);
            check(state.contains("\"presets\"")&&state.contains("\"jobs\""),"Live office");
            String voice=new String(api.raw("voice/settings",null,null),StandardCharsets.UTF_8);
            check(voice.contains("elevenlabs")&&voice.contains("fish"),"Voice services");
            System.out.println("Read-only office and voice probes passed. JVM transport only.");
        }
    }
}
