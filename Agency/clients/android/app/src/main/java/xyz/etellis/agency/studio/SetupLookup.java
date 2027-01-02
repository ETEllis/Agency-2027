package xyz.etellis.agency.studio;

import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.concurrent.Future;
import java.util.function.Consumer;

/** Read-only catalog requests stay editable and may be superseded by a paste. */
final class SetupLookup {
    private final MainActivity a;
    private final FirstRun setup;
    private Future<?> task;
    private Runnable timer;
    private volatile int generation;
    private TextView status;
    private LinearLayout results;
    private String note="";
    private boolean issue;

    SetupLookup(MainActivity a,FirstRun setup){this.a=a;this.setup=setup;}

    void bind(LinearLayout panel){
        status=a.text(panel,"",14,a.muted);
        status.setTextIsSelectable(false);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        show(note,issue);
    }

    LinearLayout results(LinearLayout panel){
        results=a.vertical();
        panel.addView(results,-1,-2);
        return results;
    }

    void reset(){
        cancel();
        status=null;
        results=null;
        note="";
        issue=false;
    }

    private void cancel(){
        generation++;
        if(timer!=null)a.ui.removeCallbacks(timer);
        if(task!=null)task.cancel(true);
        timer=null;
        task=null;
    }

    void show(String text,boolean failure){
        note=text;issue=failure;
        if(status==null)return;
        status.setTextColor(failure?a.problem:a.muted);
        status.setVisibility(text.isEmpty()?View.GONE:View.VISIBLE);
        status.setText(text);
    }

    void changed(boolean automatic){
        cancel();
        if(results!=null)results.removeAllViews();
        show("",false);
        if(automatic){
            int current=generation;
            timer=()->{
                if(current!=generation)return;
                timer=null;setup.readKey(false);
            };
            a.ui.postDelayed(timer,550);
        }
    }

    void approved(boolean local,Runnable send){
        cancel();
        int current=generation;
        if(!local&&a.state.optBoolean("localOnly",true))
            show("Allow hosted access to load this catalog. Your key hasn’t been saved.",false);
        setup.withPolicy(local,()->{
            if(current==generation&&setup.keyActive())send.run();
        });
    }

    void fetch(String loading,String failure,MainActivity.Request<JSONObject> request,Consumer<JSONObject> completed){
        if(!setup.keyActive())return;
        cancel();
        int current=generation;
        OfficeClient office=a.client;
        if(!a.online){show("Reconnect to your office and try again.",true);return;}
        show(loading,false);
        task=a.io.submit(()->{
            if(current!=generation||Thread.currentThread().isInterrupted())return;
            try {
                JSONObject result=request.send(office);
                a.ui.post(()->{
                    if(current!=generation||a.client!=office||!setup.keyActive())return;
                    task=null;
                    show("",false);
                    completed.accept(result);
                });
            } catch(Exception problem){
                a.ui.post(()->{
                    if(current!=generation||a.client!=office||!setup.keyActive())return;
                    task=null;
                    if(problem instanceof OfficeClient.Failure&&((OfficeClient.Failure)problem).status==401){
                        a.failed(problem);return;
                    }
                    // Never echo a provider response, which may include credentials.
                    show(failure,true);
                });
            }
        });
    }
}
