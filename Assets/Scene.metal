#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4 region; // visible portion of the image, in global UV coordinates
    float4 eye;    // viewer offset and depth gain
    float4 size;   // grid columns, rows, spectral strength, aspect
};
struct Vertex {
    float4 position [[position]];
    float2 uv;
    float depth;
    float2 motion;
};

constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler trilinear(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);

// Joint bilateral upsampling keeps silhouettes attached to the full-res color image.
kernel void refine(texture2d<float, access::sample> raw [[texture(0)]],
                   texture2d<float, access::sample> photo [[texture(1)]],
                   texture2d<float, access::write> outMap [[texture(2)]],
                   texture2d<float, access::write> plate [[texture(3)]],
                   uint2 id [[thread_position_in_grid]]) {
    if (id.x >= outMap.get_width() || id.y >= outMap.get_height()) return;
    float2 uv = (float2(id)+.5)/float2(outMap.get_width(),outMap.get_height());
    float2 res = float2(raw.get_width(),raw.get_height());
    float3 reference = photo.sample(linearClamp, uv).rgb;
    float approx = raw.sample(linearClamp,uv).r;
    float2 center = floor(uv*res) + .5;
    float sum = 0, weight = 0, nearSum = 0, nearWeight = 0;
    for (int y=-2; y<=2; ++y) for (int x=-2; x<=2; ++x) {
        float2 p = center + float2(x,y);
        float z = raw.sample(linearClamp,p/res).r;
        float3 delta = photo.sample(linearClamp,p/res).rgb - reference;
        float2 diff = p-uv*res;
        float w = exp2(-dot(diff,diff)*.58 - min(9.f, dot(delta,delta)*17) - abs(z-approx)*1.8);
        float nw = exp2(11*z - .92*dot(diff,diff));
        nearSum += nw*z;
        nearWeight += nw;
        sum += w*z;
        weight += w;
    }
    float local = sum/weight;
    float front = nearSum/nearWeight;
    float fixedZ = mix(local,front,smoothstep(.005f,.055f,front-local));

    // Once per photo, keep small recesses attached to the surrounding surface.
    // Limit the near bias along silhouettes to retain their original disparity.
    float zsum = 0, wsum = 0, edgeMass = 0;
    for (int y=-9; y<=9; ++y) for(int x=-9; x<=9; ++x) {
        float2 v = float2(x,y);
        float d = raw.sample(linearClamp,uv+v*2.7f/res).r;
        float dist = abs(fixedZ-d);
        edgeMass += exp2(-dot(v,v)*.056) * (1-smoothstep(.04,.17,d));
        float w = exp2(-dot(v,v)*.036 + 11.f*(d-fixedZ)) * (1-smoothstep(.36f,.61f,dist));
        zsum += d*w;
        wsum += w;
    }
    float smoothed = wsum > .0001f ? zsum/wsum : fixedZ;
    float layer = smoothstep(.035f,.25f,fixedZ);
    layer *= 1 - .95*smoothstep(.0,13.f,edgeMass) * (1-smoothstep(.33f,.68f,fixedZ));
    fixedZ = mix(fixedZ,smoothed, .95f*layer);
    outMap.write(float4(fixedZ),id);
    // Mipmaps of depth-weighted color form a multiscale background estimate.
    float visibility = exp2(-18*fixedZ);
    plate.write(float4(reference,1)*visibility,id);
}

vertex Vertex surface(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]],
                      texture2d<float> map [[texture(0)]]) {
    uint columns = uint(u.size.x) + 1;
    float2 uv = float2(id%columns,id/columns)/u.size.xy;
    float d = map.sample(linearClamp,uv).r;
    // An off-axis perspective projection about the virtual pane. Distant points
    // follow the observer, nearer points move less or cross in front of the pane.
    float z = (.76-d) * u.eye.w;
    float2 p = uv-.5;
    float2 margin = .5-abs(p);
    float2 edge = smoothstep(0.f,.205f,margin);
    float2 travel = (u.eye.xy * float2(.13,.105) - p*u.eye.z*.22) * edge;
    float2 projected = uv + travel*z/(1+z*u.eye.z*.22);
    float2 clip = (projected-u.region.xy)/u.region.zw*2-1;
    return {float4(clip.x,-clip.y,.96-.92*d,1),uv,d,travel*u.eye.w};
}

// Estimate newly visible pixels on the far side of a discontinuity. Reuse
// nearby background colors instead of stretching a thin strip of foreground.
fragment float4 shade(Vertex v [[stage_in]], constant Uniforms &u [[buffer(0)]],
                      texture2d<float> photo [[texture(0)]], texture2d<float> map [[texture(1)]],
                      texture2d<float> plate [[texture(2)]]) {
    float2 uv = v.uv;
    float2 dx = dfdx(uv), dy = dfdy(uv);
    float2 px = float2(photo.get_width(),photo.get_height());
    float lod = max(0.f,log2(max(length(dx*px),length(dy*px)))-.52);
    float3 rgb = photo.sample(trilinear,uv,level(lod)).rgb;
    float2 stepUV = 1.f/float2(map.get_width(),map.get_height());
    float2 g = float2(map.sample(linearClamp,uv+float2(stepUV.x,0)).r-map.sample(linearClamp,uv-float2(stepUV.x,0)).r,
                      map.sample(linearClamp,uv+float2(0,stepUV.y)).r-map.sample(linearClamp,uv-float2(0,stepUV.y)).r);
    float jump = -dot(g,v.motion/stepUV)*.5;
    float coatDepth = v.depth;
    float2 coatUV = uv;
    if (jump > .65f) {
        float2 normal = -normalize(g);
        float2 outward = normal * stepUV;
        float2 look = uv + outward*4;
        float farZ = map.sample(linearClamp,look).r;
        float difference = max(0.f,v.depth-farZ);
        float spread = min(1.f, difference*length(v.motion/stepUV)*.04f);
        float3 fill = 0;
        float weight = 0;
        // Fill only with texels on the adjacent layer. A global estimate of
        // the most distant surface can leak through intermediate objects.
        float2 tangent = float2(-normal.y,normal.x) * stepUV;
        for (int k = -2; k <= 2; k++) {
            float2 p = look + outward*(1+spread*4) + tangent*(float(k)*(1+spread*3));
            float z = map.sample(linearClamp,p).r;
            float w = exp2(-(z-farZ)*(z-farZ)*178-.42f*float(k*k));
            fill += photo.sample(trilinear,p,level(1.5+spread)).rgb*w;
            weight += w;
        }
        fill = (fill + .15f*photo.sample(trilinear,look,level(1.5)).rgb)/(weight+.15f);
        // The broad fill is useful for a large gap against the far background,
        // but only when its color also agrees with the local surface.
        if (farZ < .16f) {
            float2 behind = uv - difference*v.motion;
            float radius = 6.f + length((uv-behind)/stepUV)*2.6f;
            float4 average = plate.sample(trilinear,behind,level(log2(radius)));
            float3 distant = average.rgb / max(.000001f,average.a);
            float confidence = smoothstep(.003f,.04f,average.a*exp2(18*farZ));
            confidence *= 1-smoothstep(.05f,.16f,farZ);
            confidence *= 1-smoothstep(.28f,.55f,distance(distant,fill));
            fill = mix(fill,distant,confidence*spread);
        }
        float blend = smoothstep(.65f,3.f,jump);
        rgb = mix(rgb,fill,blend);
        coatDepth = mix(coatDepth,farZ,blend);
        coatUV -= difference*v.motion*blend;
    }
    // A view-dependent holographic coating, strongest on the surrounding walls.
    float halo = smoothstep(.01f,.09f,length(g));
    float backDepth = map.sample(linearClamp,uv-g/max(length(g),.001f)*stepUV*6).r;
    coatDepth = mix(coatDepth,min(coatDepth,backDepth),halo);
    float amount = u.size.z;
    if (amount > 0) {
        float phase = coatUV.x*3.9 + coatUV.y*2.8 + 3.6*u.eye.x + 2.4*u.eye.y + coatDepth;
        float3 tint = .5+.5*cos(phase+float3(0,2.0944,4.1888));
        float luma = dot(rgb,float3(.2126,.7152,.0722));
        float3 coated = rgb*(.46+.62*tint) + .22*tint*luma;
        float strength = mix(1.08,.27,smoothstep(.25f,.85f,coatDepth));
        rgb = mix(rgb,coated,amount*strength);
        rgb += amount * pow(max(0.f,cos(phase*1.65)),12.f) * .16 * luma;
    }
    return float4(rgb,1);
}
