package xyz.etellis.agency.studio;

import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;
import java.util.function.Consumer;

/** A bounded, memory-only turn for the embedded Liquid speech model. */
final class LocalUtterance {
    static final int RATE=16000,MAX_BYTES=RATE*2*30;
    private static final int SAMPLES=RATE/50; // One 20 ms speech frame.
    private volatile boolean cancelled,finished;
    final OfficeClient.Stream request=new OfficeClient.Stream();

    interface Source extends AutoCloseable {
        int read(short[] samples)throws IOException;
        @Override void close();
    }

    // Called on the voice worker only after the activity checks RECORD_AUDIO.
    @android.annotation.SuppressLint("MissingPermission")
    static Source microphone()throws IOException{
        int minimum=AudioRecord.getMinBufferSize(RATE,AudioFormat.CHANNEL_IN_MONO,AudioFormat.ENCODING_PCM_16BIT);
        if(minimum<=0)throw new IOException("No 16 kHz microphone.");
        AudioFormat format=new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(RATE).setChannelMask(AudioFormat.CHANNEL_IN_MONO).build();
        AudioRecord source=new AudioRecord.Builder().setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
                .setAudioFormat(format).setBufferSizeInBytes(Math.max(minimum,SAMPLES*8)).build();
        try{
            if(source.getState()!=AudioRecord.STATE_INITIALIZED)throw new IllegalStateException();
            source.startRecording();
            if(source.getRecordingState()!=AudioRecord.RECORDSTATE_RECORDING)throw new IllegalStateException();
        }catch(RuntimeException unavailable){source.release();throw new IOException("Microphone unavailable.");}
        return new Source(){
            public int read(short[] samples){return source.read(samples,0,samples.length,AudioRecord.READ_BLOCKING);}
            public void close(){
                try{source.stop();}catch(RuntimeException ignored){}
                source.release();
            }
        };
    }

    void cancel(){cancelled=true;}
    void finish(){finished=true;}
    boolean cancelled(){return cancelled;}

    byte[] read(Source source,Consumer<Float> meter)throws IOException{
        short[] frame=new short[SAMPLES];
        byte[] capacity=new byte[MAX_BYTES];
        ByteBuffer out=ByteBuffer.wrap(capacity).order(ByteOrder.LITTLE_ENDIAN);
        int loud=0,quiet=0,heard=0,frames=0;
        double floor=70;
        try(Source audio=source){
            while(!cancelled&&!finished&&out.remaining()>=frame.length*2){
                int count=audio.read(frame);
                if(count<=0||count>frame.length)throw new IOException("Recording stopped.");
                double energy=0;
                for(int i=0;i<count;i++){
                    out.putShort(frame[i]);
                    energy+=frame[i]*(double)frame[i];
                }
                double rms=Math.sqrt(energy/count);
                if((frames++&1)==0)meter.accept((float)Math.max(0,Math.min(1,(20*Math.log10(Math.max(1,rms)/32768d)+56)/40)));
                if(rms>Math.max(180,floor*3.4)){
                    loud+=count;
                    if(loud>=RATE/12)heard=loud;
                    quiet=0;
                }else{
                    if(heard==0){floor=.92*floor+.08*rms;loud=Math.max(0,loud-count);}
                    quiet+=count;
                }
                if(heard>0&&quiet>=RATE*6/5||heard==0&&out.position()>=RATE*2*7)break;
            }
            if(cancelled||heard==0)return new byte[0];
            return Arrays.copyOf(capacity,out.position());
        }finally{
            Arrays.fill(frame,(short)0);
            Arrays.fill(capacity,(byte)0);
        }
    }
}
