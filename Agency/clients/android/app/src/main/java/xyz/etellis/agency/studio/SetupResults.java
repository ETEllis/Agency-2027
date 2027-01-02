package xyz.etellis.agency.studio;

import static xyz.etellis.agency.studio.OfficeClient.items;

import android.graphics.Typeface;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;
import org.json.JSONObject;

import java.net.URI;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** Bounded, searchable native lists. Account metadata stays in this view. */
final class SetupResults {
    private static final List<String> ACCOUNTS=Arrays.asList(
            "platform.openai.com","console.anthropic.com","platform.claude.com","aistudio.google.com",
            "openrouter.ai","platform.deepseek.com","console.groq.com","console.mistral.ai","console.x.ai",
            "api.together.ai","platform.moonshot.ai","platform.kimi.ai","fireworks.ai","platform.minimax.io",
            "z.ai","modelstudio.console.alibabacloud.com","refuseless.com","www.refuseless.com","elevenlabs.io","fish.audio");
    static String accountHost(String raw){
        try{
            URI target=new URI(raw);
            String authority=target.getRawAuthority();
            if("https".equals(target.getScheme())&&ACCOUNTS.contains(authority)
                    &&target.getRawUserInfo()==null&&target.getRawQuery()==null&&target.getRawFragment()==null
                    &&!target.getRawPath().startsWith("//"))return authority;
        }catch(Exception ignored){}
        return "";
    }
    static List<JSONObject> providers(JSONObject scan,boolean standalone){
        List<JSONObject> options=new ArrayList<>();
        for(JSONObject p:items(scan,"providers")){
            String type=p.optString("provider");
            if(type.isEmpty()||"starter".equals(type)||"apple".equals(type))continue;
            if(standalone&&("local".equals(p.optString("method"))||
                    FirstRun.localEndpoint(type,p.optString("baseURL"),""))&&SetupChoices.installedModel(p)==null)continue;
            options.add(p);
        }
        return options;
    }
    static final class Entry {
        final String title,detail,filter;
        final Runnable select;
        Entry(String title,String detail,String search,Runnable select){
            this.title=title;this.detail=detail;this.select=select;
            this.filter=(title+" "+detail+" "+search).toLowerCase(Locale.ROOT);
        }
    }
    private static final class Choices extends BaseAdapter {
        final MainActivity a;
        final List<Entry> all,shown=new ArrayList<>();
        Choices(MainActivity owner,List<Entry> entries){a=owner;all=entries;shown.addAll(all);}
        void filter(String q){
            shown.clear();
            String word=q.trim().toLowerCase(Locale.ROOT);
            for(Entry row:all)if(row.filter.contains(word))shown.add(row);
            notifyDataSetChanged();
        }
        public int getCount(){return shown.size();}
        public Entry getItem(int i){return shown.get(i);}
        public long getItemId(int i){return i;}
        public View getView(int i,View recycled,ViewGroup parent){
            LinearLayout lines;
            if(recycled instanceof LinearLayout)lines=(LinearLayout)recycled;
            else{
                lines=a.vertical();lines.setGravity(Gravity.CENTER_VERTICAL);
                lines.setPadding(a.dp(11),a.dp(5),a.dp(9),a.dp(5));
                lines.setMinimumHeight(a.dp(58));lines.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_YES);
                for(int n=0;n<2;n++){
                    TextView text=a.text(lines,"",n==0?16:13,n==0?a.ink:a.muted);
                    text.setTextIsSelectable(false);text.setFocusable(false);
                    text.setClickable(false);text.setLongClickable(false);
                    text.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
                    text.setPadding(0,0,0,0);text.setMaxLines(2);
                    text.setEllipsize(android.text.TextUtils.TruncateAt.END);
                    if(n==0){
                        text.setTypeface(Typeface.create(Typeface.DEFAULT,570,false));
                        text.setCompoundDrawablesRelative(null,null,a.glyph("arrow",a.relay,16),null);
                    }
                }
            }
            Entry entry=getItem(i);
            ((TextView)lines.getChildAt(0)).setText(entry.title);
            ((TextView)lines.getChildAt(1)).setText(entry.detail);
            lines.setContentDescription(entry.title+". "+entry.detail);
            return lines;
        }
    }

    static void draw(MainActivity a,LinearLayout parent,String name,List<Entry> entries,boolean enabled){
        if(entries.isEmpty())return;
        Choices choices=new Choices(a,entries);
        ListView list=new ListView(a.palette);
        list.setSaveEnabled(false);list.setContentDescription(name);
        list.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS);
        list.setBackground(a.surface(a.dark?0x23000000:0x08ffffff,15));
        list.setDivider(new android.graphics.drawable.ColorDrawable(a.rule));list.setDividerHeight(1);
        list.setSelector(a.pressed(0,12,0x223ba1a3));list.setNestedScrollingEnabled(true);
        list.setSoundEffectsEnabled(false);list.setEnabled(enabled);
        list.setAdapter(choices);
        list.setOnItemClickListener((v,row,pos,id)->{
            if(!list.isEnabled()||pos<0||pos>=choices.getCount())return;
            a.tactile(row,false);choices.getItem(pos).select.run();
        });
        if(entries.size()>4){
            EditText search=a.edit(parent,"Search "+name.toLowerCase(Locale.ROOT),"",false);
            search.setEnabled(enabled);search.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
            search.setImportantForContentCapture(View.IMPORTANT_FOR_CONTENT_CAPTURE_NO);
            search.setImeOptions(search.getImeOptions()|android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
            a.observe(search,text->{choices.filter(text);list.setSelection(0);});
        }
        list.setOnTouchListener((v,e)->{
            boolean end=e.getActionMasked()==MotionEvent.ACTION_UP||e.getActionMasked()==MotionEvent.ACTION_CANCEL;
            v.getParent().requestDisallowInterceptTouchEvent(!end&&(list.canScrollVertically(1)||list.canScrollVertically(-1)));
            return false;
        });
        int size=Math.round(60*Math.min(1.9f,Math.max(1,a.getResources().getConfiguration().fontScale)));
        parent.addView(list,-1,a.dp(size*Math.min(4,entries.size())));
        TextView empty=a.text(parent,"No matches. Try another name.",14,a.muted);
        empty.setVisibility(View.GONE);list.setEmptyView(empty);
    }
}
