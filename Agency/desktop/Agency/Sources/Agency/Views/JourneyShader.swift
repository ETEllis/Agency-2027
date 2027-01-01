/// Shared between the Xcode, Swift Package and standalone builds. Compiled
/// once per process so the direct build needs no separately shipped metallib.
enum JourneyShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Camera {
        float2 scale, center, eye;
        float time;
        int scene;
        float night;
    };
    struct Vertex {
        float4 position [[position]];
        float2 uv;
    };

    // Inverse depth of the architectural opening, terrain, water and foreground.
    // The geometry is authored in the original image's coordinates. All view
    // sizes share the same scene, including the two dedicated coastal plates.
    float relief(float2 p, int s) {
        float x=p.x, y=p.y;
        if (s <= 2) {
            float2 q = s==1 ? (p-float2(.768,.416))/float2(.219,.39)
                            : (p-float2(.54,.22))/float2(.463,.197);
            float frame = smoothstep(.916,1.018,length(float2(q.x,min(q.y,0.0))));
            frame = max(frame,smoothstep(.93,1.03,q.y));
            return mix(.07+.18*saturate(q.y),.93,frame);
        }
        if (s==3) {
            float tower = (1-smoothstep(.008,.03,abs(x-.687))) * (1-smoothstep(.32,.39,y));
            float mountains = .018 + .036*smoothstep(.23,.37,y);
            float bank = .623-.042*x;
            float city = .12 + .16*smoothstep(.42,bank,y);
            float land = mix(mountains,city,smoothstep(.33,.42,y));
            float river = .29 + .27*smoothstep(bank,.836,y);
            float nearBank = .81-.018*sin(13*x)-.011*cos(31*x);
            float front = smoothstep(nearBank-.036,nearBank+.033,y);
            return mix(mix(land,river,smoothstep(bank-.028,bank+.025,y)),.96,front)+.048*tower;
        }
        if (s==4) {
            float sea = .045+.43*smoothstep(.418,.765,y);
            float canopy = 1-smoothstep(.04,.098,y+.13*(x-.69)*(x-.69));
            float deck = smoothstep(.70-.07*x,.76-.07*x,y);
            return mix(sea,.98,max(max(canopy,deck),1-smoothstep(.04,.089,x)));
        }
        if (s==5) {
            float trees = smoothstep(.44+.24*x,.60+.21*x,y);
            float sill = max(1-smoothstep(.14,.19,x),smoothstep(.717+.11*x,.79+.11*x,y));
            return mix(.045+.13*smoothstep(.31,.65,y)+.31*trees,.94,sill);
        }
        if (s==6) {
            float veranda = max(1-smoothstep(.223,.276,x),smoothstep(.787,.832,y));
            float tree = smoothstep(.65,.94,x)*(1-smoothstep(.27,.50,y));
            return mix(.10+.32*smoothstep(.32,.82,y)+.3*tree,.90,veranda);
        }
        float2 q = (p-float2(.724,.598))/float2(.49,.595);
        float arch = smoothstep(.955,1.03,length(float2(q.x,min(q.y,0.0))));
        return mix(.047+.54*smoothstep(.55,.914,y),.96,max(arch,smoothstep(.865,.91,y)));
    }

    // Reconstruct a perspective mesh from the fixed lens, then move the
    // viewpoint in world space. Near objects occlude the particles behind them.
    float4 project(float2 uv, float distance, constant Camera &c) {
        float t=c.time;
        float3 eye=float3(.014*c.eye.x+.0044*sin(.24*t),.011*c.eye.y+.0028*sin(.29*t),.006*sin(.19*t));
        float3 point=float3((uv-c.center)*distance,distance)-eye;
        return float4(point.xy*c.scale*float2(2,-2),point.z-.58,point.z);
    }

    vertex Vertex worldVertex(uint id [[vertex_id]], constant Camera &c [[buffer(0)]]) {
        float2 uv=float2(id%241,id/241)/float2(240,160);
        return {project(uv,1./relief(uv,c.scene),c),uv};
    }

    float hash(float2 p) {
        float3 q=fract(p.xyx*float3(.1031,.1030,.0973));
        q+=dot(q,q.yzx+33.33);
        return fract((q.x+q.y)*q.z);
    }
    float band(float delta,float width){return 1.-smoothstep(0.,width,abs(delta));}
    fragment half4 worldPixel(Vertex in [[stage_in]], constant Camera &c [[buffer(0)]],
                              texture2d<float> image [[texture(0)]]) {
        constexpr sampler linearSampler(filter::linear,address::clamp_to_edge);
        float2 p=in.uv;
        float x=p.x,y=p.y,t=c.time;
        int s=c.scene;
        float3 color=image.sample(linearSampler,p).rgb;
        float wave=sin(y*617.+sin(x*64.+t*1.5)+t*2.7)+sin(y*909.-x*17.-t*1.9);
        if(s==3) {
            // The bridge's two lanes have independent traffic. River glints
            // are occluded at the deck, the near bank and the concrete piers.
            float u=saturate((x-.423)/.577);
            float road=.522+.184*u+.045*u*u;
            float width=.007+.009*u;
            float lane=y-road;
            float water=smoothstep(.632-.042*x,.65-.042*x,y)*(1.-smoothstep(.752,.795,y));
            water*=smoothstep(width,width+.013,abs(lane));
            float reflected=water*smoothstep(.18,.72,color.r);
            color+=float3(1.,.70,.32)*reflected*.095*wave;
            if(x>.423 && abs(lane)<width){
                float curve=log(1.+u*1.9);
                float direction=lane<0.?1.:-1.;
                float lights=band(fract(curve*12.-direction*t*.52)-.5,.125);
                lights*=band(abs(lane)-.0028-.0018*u,.003+.001*u);
                color+=lights*(direction>0.?float3(.85,.96,1.):float3(.92,.16,.04));
            }
            float beacon=length((p-float2(.687,.234))*float2(1.6,1.));
            color+=float3(1.,.09,.03)*band(beacon,.006)*pow(saturate(cos(2.7*t)),14.);
            if(y>.347 && y<.56) {
                float seed=hash(floor(p*float2(520,325)));
                color*=1.+.13*sin(t*.95+seed*443.)*smoothstep(.35,.95,color.r)*step(.74,seed);
            }
        } else if(s==1 || s==2 || s==4 || s==6) {
            float pool=0.;
            if(s==1) pool=step(.57,y)*step(y,.80)*step(.56,x)*step(x,.947);
            if(s==2) pool=step(.19,y)*step(y,.37)*step(.09,x)*step(x,.84);
            if(s==4) pool=step(.44,y)*step(y,.646)*step(.061,x);
            if(s==6) pool=band(x-.64,.15)*band(y-.686,.11);
            float glitter=pow(saturate(wave*.5),6.)*smoothstep(.18,.8,color.b);
            color+=pool*(glitter*.19+wave*.017)*float3(1.,.95,.82);
            if(s==6) {
                float r=length((p-float2(.66,.707))*float2(1.,3.6));
                float age=fract(t*.225);
                color+=.12*band(r-age*.092,.004)*sin(age*3.14159);
            }
        } else if(s==7) {
            float glow=band(length((p-float2(.92,.477))*float2(1.6,1)),.29);
            color+=glow*(.047+.043*sin(t*.53))*float3(1.,.78,.35);
        }
        color*=mix(float3(1),float3(.61,.69,.80),.72*c.night);
        return half4(half3(color),1);
    }

    struct Mote { float4 position [[position]]; float2 point; float4 tone; };
    vertex Mote airVertex(uint id [[vertex_id]],uint n [[instance_id]],constant Camera &c [[buffer(0)]]) {
        const float2 corner[6]={{-1,-1},{1,-1},{1,1},{-1,-1},{1,1},{-1,1}};
        float2 quad=corner[id];
        float a=hash(float2(n,1)),b=hash(float2(n,2)),k=hash(float2(n,3));
        float t=c.time, z=1.32+4.6*k;
        float phase=6.283*a+t*(.96+k);
        float2 uv;
        float2 size=float2(.002,.0032);
        float4 color=float4(1.,1.,1.,.65);
        if(c.scene==5){ // Two wind components carry snow past the carriage.
            uv=float2(fract(a-t*.046/z+.014*sin(phase)),fract(b+t*(.042+.031*k)));
            size*=1.8;
        } else if(c.scene==6){ // Maple leaves tumble into the pond.
            float age=fract(b+t*(.049+.018*k));
            uv=float2(.49+.45*a+.038*sin(phase)-.11*age,.105+.608*age);
            size=float2(.018,.029);
            float angle=phase+.83*sin(phase);
            quad=float2x2(cos(angle),sin(angle),-sin(angle),cos(angle))*float2(quad.x,quad.y*(.55+.39*sin(phase)));
            color=float4(1.,.26+.41*k,.057,.93*smoothstep(.0,.13,age)*(1.-smoothstep(.87,1.,age)));
        } else if(c.scene==4){ // Spray follows a ballistic arc behind the rail.
            float age=fract(b+t*(.48+.38*k));
            z=1.3+1.05*k;
            uv=float2(.54+.41*a+.075*age,.659-.46*(.36+k)*age*(1.-age));
            color.a=.82*sin(age*3.14159);
        } else { // Fine backlit grains, with a slow crosswind over the dune.
            uv=float2(.23+.77*fract(a+t*.04/z),.62+.18*b+.009*sin(phase));
            color=float4(1.,.75,.41,.56*(.5+.5*sin(phase)));
            size*=1.7;
        }
        return {project(uv+quad*size/z,z,c),corner[id],color};
    }
    fragment half4 airPixel(Mote m [[stage_in]],constant Camera &c [[buffer(0)]]) {
        float radius=length(m.point);
        if(c.scene==6) radius+=.23*cos(5.*atan2(m.point.y,m.point.x));
        return half4(half3(m.tone.rgb),half(m.tone.a*(1.-smoothstep(.32,1.,radius))));
    }
    """
}
