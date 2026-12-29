import CoreImage

private enum Scene {
    static let landscape = Correction.kernel("""
        kernel vec4 landscape(__sample p, __sample soft, __sample green, __sample sky, __sample cloud,
                              __sample water, __sample depth, vec4 amounts, vec4 contrast) {
            vec3 c = p.rgb;
            float y = dot(c,vec3(0.2126,0.7152,0.0722));
            vec3 warm = vec3(0.34,0.09,-0.28);
            c += warm*amounts.x*c*(1.0-smoothstep(0.65,1.2,y));
            c += (c-y)*green.r*amounts.y*0.65;
            vec3 axis = vec3((p.r+p.g+p.b)/3.0);
            c += ((p.brg-p.gbr)*0.57735*amounts.z+(p.rgb-axis)*contrast.w)*green.r;
            c += vec3(-0.15,-0.04,0.22)*amounts.w*sky.r*(1.0-cloud.r)*c;
            vec3 detail = p.rgb-soft.rgb;
            c += (detail+0.16*(y-0.55))*cloud.r*contrast.x;
            c += detail*depth.r*contrast.y*1.6;
            c += (detail+vec3(-0.18,0.12,0.24)*p.rgb)*water.r*contrast.z;
            return vec4(c,p.a);
        }
        """)

    static let portrait = Correction.kernel("""
        kernel vec4 portrait(__sample p, __sample soft, __sample skin, __sample face, __sample eye,
                             __sample white, __sample teeth, vec4 tone, vec4 detail, float bleach) {
            float y = dot(p.rgb,vec3(0.2126,0.7152,0.0722));
            vec3 high = p.rgb-soft.rgb;
            float edge = 1.0-smoothstep(0.03,0.25,length(high));
            vec3 c = p.rgb-high*edge*tone.x*skin.r;
            c *= exp2(tone.y*skin.r+detail.y*face.r);
            c *= 1.0+(vec3(0.36,-0.11,-0.08)*tone.z+vec3(0.25,0.03,-0.25)*tone.w)*skin.r;
            c *= 1.0-0.4*detail.x*skin.r*smoothstep(0.32,0.95,y);
            c += high*eye.r*detail.z*1.6;
            c += max(vec3(0.0),1.0-c)*white.r*detail.w*0.4;
            float l = dot(c,vec3(0.2126,0.7152,0.0722));
            c = mix(c,vec3(l+0.24*max(0.0,1.0-l)),bleach*teeth.r);
            return vec4(c,p.a);
        }
        """)

    // Blur premultiplied background only, to avoid spreading the subject into the surroundings.
    static let cutout = Correction.kernel("""
        kernel vec4 cutout(__sample p, __sample person) { return p*(1.0-person.r); }
        """)
    static let background = Correction.kernel("""
        kernel vec4 background(__sample p, __sample soft, __sample person) {
            float weight = (1.0-person.r)*smoothstep(0.01,0.12,soft.a);
            return vec4(mix(p.rgb,soft.rgb/max(0.001,soft.a),weight),p.a);
        }
        """)

    static let relight = Correction.kernel("""
        kernel vec4 relight(__sample p, __sample depth, vec4 light, float split, float width) {
            float t = smoothstep(split-width,split+width,depth.r);
            vec2 v = mix(light.xy,light.zw,t);
            return vec4(p.rgb*exp2(v.x)*(1.0+vec3(0.28,0.04,-0.28)*v.y),p.a);
        }
        """)

    static let air = Correction.kernel("""
        kernel vec4 atmosphere(__sample p, __sample depth, vec3 air, vec4 sun, float count, float warmth) {
            float distance = mix(1.0,depth.r,air.z);
            vec3 c = mix(p.rgb,vec3(0.86,0.91,0.98),distance*air.x*0.85);
            c = mix(c,vec3(0.61,0.59,0.54),distance*distance*air.y*0.55);
            vec2 d = destCoord()-sun.xy;
            float r = length(d)/sun.z;
            float angle = atan(d.y,d.x+0.00001);
            float beam = pow(clamp(0.5+0.5*cos(angle*count),0.0,1.0),5.0);
            float intensity = sun.w*(1.0-smoothstep(0.0,1.0,r))*mix(1.0,0.09+0.91*beam,smoothstep(0.0,0.13,r));
            c += intensity*vec3(1.0+0.45*warmth,1.0,1.0-0.6*warmth)*max(vec3(0.0),1.0-c);
            return vec4(c,p.a);
        }
        """)
}

extension CIImage {
    func adjustScene(_ values: [Adjustment: Double], regions: RegionAnalysis) -> CIImage {
        guard !Adjustment.sceneControls.isDisjoint(with: values.keys) else { return self }
        let bounds = extent, side = max(bounds.width, bounds.height)
        let black = CIImage(color: .black).cropped(to: bounds)
        func area(_ key: SceneTarget) -> CIImage? {
            key.needed(for: values) ? regions.target(key, in: bounds) : nil
        }
        var image = self
        func blur(_ source: CIImage, _ sigma: Double) -> CIImage {
            source.blurred(sigma: sigma*side)
        }
        let green = area(.green)
        let sky = area(.sky)
        let cloud = area(.cloud)
        let water = area(.water)
        let depth = area(.depth)
        if values.hasChanges(.golden, .distant) || green != nil || sky != nil || cloud != nil || water != nil {
            let soft = values.hasChanges(.clouds, .water, .distant) ? blur(image, 0.009) : image
            let hue = values.value(.foliageHue)*Double.pi/180
            image = Scene.landscape.apply(extent: bounds, arguments: [
                image, soft, green ?? black, sky ?? black, cloud ?? black, water ?? black, depth ?? black,
                CIVector(x: values.fraction(.golden), y: values.fraction(.foliage), z: sin(hue), w: values.fraction(.skyBoost)),
                CIVector(x: values.fraction(.clouds), y: values.fraction(.distant), z: values.fraction(.water), w: cos(hue)-1)])!
        }
        let skin = area(.skin)
        let face = area(.face)
        let eyes = area(.eyes)
        let whites = area(.whites)
        let teeth = area(.teeth)
        if skin != nil || face != nil || eyes != nil || whites != nil || teeth != nil {
            let soft = values.hasChanges(.skinSmooth, .eyeClarity) ? blur(image, 0.0025) : image
            image = Scene.portrait.apply(extent: bounds, arguments: [
                image, soft, skin ?? black, face ?? black, eyes ?? black, whites ?? black, teeth ?? black,
                CIVector(x: values.fraction(.skinSmooth), y: values.fraction(.skinLight), z: values.fraction(.skinRed), w: values.fraction(.skinWarm)),
                CIVector(x: values.fraction(.shine), y: values.fraction(.faceLight), z: values.fraction(.eyeClarity), w: values.fraction(.sclera)),
                values.fraction(.teeth)])!
        }
        if let person = area(.person) {
            let background = Scene.cutout.apply(extent: bounds, arguments: [image, person])!
            image = Scene.background.apply(extent: bounds, arguments: [
                image, blur(background, 0.015*values.fraction(.backgroundBlur)), person])!
        }
        if let depth, values.hasChanges(.nearLight, .nearWarm, .farLight, .farWarm) {
            image = Scene.relight.apply(extent: bounds, arguments: [
                image, depth,
                CIVector(x: values.fraction(.nearLight), y: values.fraction(.nearWarm), z: values.fraction(.farLight), w: values.fraction(.farWarm)),
                values.fraction(.splitDepth), max(0.001, values.fraction(.boundary)/2)])!
        }
        if values.hasChanges(.fog, .mist, .rays) {
            image = Scene.air.apply(extent: bounds, arguments: [
                image, depth ?? black,
                CIVector(x: values.fraction(.fog), y: values.fraction(.mist), z: values.fraction(.airDepth)),
                CIVector(x: values.fraction(.sunX)*bounds.width, y: (1-values.fraction(.sunY))*bounds.height,
                         z: side*values.fraction(.rayLength), w: values.fraction(.rays)), values.value(.rayCount), values.fraction(.sunWarm)])!
        }
        return image
    }
}
