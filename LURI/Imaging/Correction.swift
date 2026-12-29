import CoreImage
import Metal

// Fixed kernels shared by every recipe. Keep the Command Line Tools build independent of metalc.
enum Correction {
    // Use Metal on devices supporting dynamic libraries. Older GPUs use the same
    // arithmetic in Core Image Kernel Language, with only type spellings changed.
    static func kernel(_ source: String) -> CIColorKernel {
        compiled(source) as? CIColorKernel ?? CIColorKernel(source: source)!
    }

    static func warp(_ source: String) -> CIWarpKernel {
        compiled(source) as? CIWarpKernel ?? CIWarpKernel(source: source)!
    }

    private static func compiled(_ source: String) -> CIKernel? {
        guard MTLCreateSystemDefaultDevice()?.supportsDynamicLibraries == true else { return nil }
        var programSource = source
        if source.contains("destCoord()"), let signatureEnd = source.firstIndex(of: ")") {
            programSource.insert(contentsOf: ", coreimage::destination destination", at: signatureEnd)
        }
        let metal = programSource.replacingOccurrences(of: "atan(", with: "atan2(")
            .replacingOccurrences(of: "destCoord()", with: "destination.coord()")
            .replacingOccurrences(of: "kernel vec2", with: "[[ stitchable ]] float2")
            .replacingOccurrences(of: "vec2", with: "float2")
            .replacingOccurrences(of: "kernel vec4", with: "[[ stitchable ]] float4")
            .replacingOccurrences(of: "__sample", with: "coreimage::sample_t")
            .replacingOccurrences(of: "vec3", with: "float3")
            .replacingOccurrences(of: "vec4", with: "float4")
        let program = "#include <metal_stdlib>\nusing namespace metal;\n" + metal
        return try? CIKernel.kernels(withMetalString: program).first
    }

    static let applyDelta = kernel("""
        kernel vec4 applyDelta(__sample p, __sample delta) {
            return vec4(p.rgb + delta.rgb, p.a);
        }
        """)

    static let cast = kernel("""
        kernel vec4 neutralize(__sample p, __sample mean, float amount) {
            float level = dot(mean.rgb, vec3(0.2126, 0.7152, 0.0722));
            vec3 gain = clamp((level + 0.02) / (mean.rgb + 0.02), 0.65, 1.55);
            return vec4(p.rgb * mix(vec3(1.0), gain, amount), p.a);
        }
        """)

    static let detail = kernel("""
        kernel vec4 detail(__sample p, __sample blurred, float amount) {
            float d = dot(p.rgb - blurred.rgb, vec3(0.2126, 0.7152, 0.0722));
            return vec4(p.rgb + amount * d / (1.0 + 4.0 * abs(d)), p.a);
        }
        """)

    // Interpolate corrections between neighboring hue centers, including magenta → red.
    static let mixer = kernel("""
        kernel vec4 mixer(__sample p, float shift, vec3 red, vec3 orange, vec3 yellow,
                          vec3 green, vec3 aqua, vec3 blue, vec3 purple, vec3 magenta) {
            vec3 c = clamp(p.rgb, 0.0, 1.0);
            float hi = max(max(c.r,c.g),c.b);
            float lo = min(min(c.r,c.g),c.b);
            float d = max(hi-lo, 0.00001);
            float h = hi == c.r ? (c.g-c.b)/d : (hi == c.g ? 2.0+(c.b-c.r)/d : 4.0+(c.r-c.g)/d);
            h = fract(h/6.0 + shift/360.0 + 1.0) * 360.0;
            vec3 v = mix(red, orange, smoothstep(0.0,30.0,h));
            v = mix(v, yellow, smoothstep(30.0,60.0,h));
            v = mix(v, green, smoothstep(60.0,120.0,h));
            v = mix(v, aqua, smoothstep(120.0,180.0,h));
            v = mix(v, blue, smoothstep(180.0,240.0,h));
            v = mix(v, purple, smoothstep(240.0,270.0,h));
            v = mix(v, magenta, smoothstep(270.0,315.0,h));
            v = mix(v, red, smoothstep(315.0,360.0,h));
            float l = (hi+lo)*0.5;
            float s = (hi-lo) / max(0.00001, 1.0-abs(2.0*l-1.0));
            l = l + v.z * min(l,1.0-l) * smoothstep(0.0,0.15,s);
            s = clamp(s*(1.0+v.y),0.0,1.0);
            vec3 wheel = abs(fract((h+v.x)/360.0 + vec3(0.0,0.6666667,0.3333333))*6.0-3.0);
            vec3 rgb = l + (clamp(wheel-1.0,0.0,1.0)-0.5)*s*(1.0-abs(2.0*l-1.0));
            return vec4(p.rgb + (rgb-c), p.a);
        }
        """)
}
