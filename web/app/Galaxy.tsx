"use client";

import { useEffect, useRef, useState } from "react";
import { Pause, Play } from "lucide-react";
import "./Galaxy.css";

const vertex = `#version 300 es
in vec2 aPosition;
void main() { gl_Position = vec4(aPosition, 0., 1.); }`;

// Galaxy's palette, repulsion and warp paths are always enabled here.
const fragment = `#version 300 es
precision highp float;
uniform vec2 uResolution, uFocal, uMouse;
uniform float uTime, uDepth, uWarp, uReveal, uMouseActiveFactor;
out vec4 outColor;

float Hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float tris(float x) {
  return 1. - smoothstep(0., 1., abs(2. * fract(x) - 1.));
}

float Star(vec2 uv, float flare, vec2 radial, float invReach) {
  float along = dot(uv, radial);
  float across = dot(uv, vec2(-radial.y, radial.x));
  float d = length(vec2(along / uWarp, across));
  float m = .009 / max(.002, d);
  float rays = 1. - smoothstep(0., 1., abs(uv.x * uv.y * 1000.));
  m += rays * flare * .24;
  return m * (1. - smoothstep(.35, .93, length(uv) * invReach));
}

vec3 StarLayer(vec2 uv, vec2 radial, vec2 repelAt, float scale) {
  vec3 col = vec3(0.);
  vec2 gv = fract(uv) - .5;
  vec2 id = floor(uv);
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 offset = vec2(float(x), float(y));
      vec2 si = id + offset;
      float seed = Hash21(si);
      float size = fract(seed * 345.32);
      float gloss = abs(fract(uTime / (3. * seed + 1.)) * 2. - 1.);
      float flare = smoothstep(.9, 1., size) * gloss;
      float pick = Hash21(si + 7.);
      vec3 base = pick < .16 ? vec3(1.,.32,.13) :
                  pick < .65 ? vec3(.35,.63,1.) : vec3(1.,.91,.75);
      vec2 pad = vec2(tris(seed * 34. + uTime / 40.), tris(seed * 38. + uTime / 90.)) - .5;
      vec2 away = si + .5 + pad - repelAt;
      float dist = length(away);
      float q = dist / (scale * .18);
      float cells = .06 * uMouseActiveFactor * scale * exp(-q*q);
      float moved = cells * inversesqrt(1. + cells*cells*2.78);
      vec2 shift = away * (moved / max(dist,.0001));
      float star = Star(gv - offset - pad - shift, flare, radial, 1. / (1. - moved));
      float twinkle = .85 + .3 * tris(uTime + seed * 6.2831);
      col += star * twinkle * size * base;
    }
  }
  return col;
}

void main() {
  vec2 aspect = uResolution / uResolution.y;
  vec2 uv = gl_FragCoord.xy / uResolution.y - uFocal * aspect;
  vec2 repelAt = (uMouse - uFocal) * aspect;
  float angle = uTime * .016;
  mat2 rotation = mat2(cos(angle), -sin(angle), sin(angle), cos(angle));
  uv = rotation * uv;
  repelAt = rotation * repelAt;
  vec2 radial = uv / max(.0001, length(uv));
  vec3 col = vec3(0.);
  for (int k = 0; k < 4; k++) {
    float i = float(k) / 4.;
    float depth = fract(i + uDepth);
    float scale = mix(24., 1.5, depth);
    float fade = depth * (1. - smoothstep(.88, 1., depth));
    vec2 offset = vec2(i * 453.32);
    col += StarLayer(uv*scale+offset, radial, repelAt*scale+offset, scale) * fade;
  }
  col *= uReveal;
  float alpha = smoothstep(.03,.24,length(col));
  outColor = vec4(col * alpha, alpha);
}`;

export default function Galaxy() {
  const ref = useRef<HTMLCanvasElement>(null);
  const [paused, setPaused] = useState(false);
  const [supported, setSupported] = useState(false);
  const pausedRef = useRef(false);
  const wakeRef = useRef<(() => void) | null>(null);

  useEffect(() => {
    const canvas = ref.current;
    const patch = canvas?.parentElement?.querySelector(".patch");
    const gl = canvas?.getContext("webgl2", {
      antialias: false,
      depth: false,
      stencil: false,
    });
    if (!canvas || !gl || !patch) return;
    const program = gl.createProgram();
    for (const [type, source] of [
      [gl.VERTEX_SHADER, vertex],
      [gl.FRAGMENT_SHADER, fragment],
    ] as const) {
      const shader = gl.createShader(type);
      if (!shader) {
        gl.deleteProgram(program);
        return;
      }
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    gl.bindAttribLocation(program, 0, "aPosition");
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      gl.deleteProgram(program);
      return;
    }
    gl.useProgram(program);
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(
      gl.ARRAY_BUFFER,
      new Float32Array([-1, -1, 3, -1, -1, 3]),
      gl.STATIC_DRAW,
    );
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    const uniform = (name: string) => gl.getUniformLocation(program, name);
    const time = uniform("uTime"),
      depth = uniform("uDepth"),
      warp = uniform("uWarp");
    const mouse = uniform("uMouse"),
      active = uniform("uMouseActiveFactor"),
      reveal = uniform("uReveal");
    let raf = 0,
      last = 0,
      visible = true;
    let t = 0,
      z = 0,
      boost = 0,
      progress = 0,
      strength = 0;
    let x = 0.5,
      y = 0.5,
      mx = 0.5,
      my = 0.5,
      inside = false;

    function frame(now: number) {
      raf = 0;
      if (!visible || document.hidden || !gl) return;
      const dt = pausedRef.current
        ? 0
        : Math.min((now - last) / 1000 || 0.016, 0.05);
      last = now;
      t += dt;
      progress = Math.min(1, progress + dt / 2.2);
      boost = Math.max(boost * Math.exp(-dt * 1.3), (1 - progress) ** 2 * 1.4);
      z += dt * (0.19 + boost * 0.63);
      const follow = 1 - Math.exp(-dt / 0.325);
      mx += (x - mx) * follow;
      my += (y - my) * follow;
      strength += (Number(inside) - strength) * follow;
      gl.uniform1f(time, t);
      gl.uniform1f(depth, z % 1);
      gl.uniform1f(warp, 18 + boost * 34);
      gl.uniform1f(reveal, Math.min(1, 0.5 + progress * 3));
      gl.uniform2f(mouse, mx, my);
      gl.uniform1f(active, strength);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      if (!pausedRef.current) raf = requestAnimationFrame(frame);
    }
    function wake() {
      last = performance.now();
      if (!raf) raf = requestAnimationFrame(frame);
    }
    const reduce = matchMedia("(prefers-reduced-motion: reduce)");
    const preference = () => {
      pausedRef.current = reduce.matches;
      if (reduce.matches) {
        progress = 1;
        boost = 0;
      }
      setPaused(reduce.matches);
      wake();
    };
    const resize = new ResizeObserver(() => {
      const rect = canvas.getBoundingClientRect(),
        logo = patch.getBoundingClientRect();
      const ratio = Math.min(devicePixelRatio, 1.5, 1500 / rect.width);
      canvas.width = Math.round(rect.width * ratio);
      canvas.height = Math.round(rect.height * ratio);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform2f(uniform("uResolution"), canvas.width, canvas.height);
      gl.uniform2f(
        uniform("uFocal"),
        (logo.left + logo.width / 2 - rect.left) / rect.width,
        1 - (logo.top + logo.height / 2 - rect.top) / rect.height,
      );
      wake();
    });
    resize.observe(canvas);
    resize.observe(patch);
    const observer = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      if (visible) wake();
    });
    observer.observe(canvas);
    const hero = canvas.parentElement!;
    const move = (event: PointerEvent) => {
      const rect = canvas.getBoundingClientRect();
      x = (event.clientX - rect.left) / rect.width;
      y = 1 - (event.clientY - rect.top) / rect.height;
      inside = true;
    };
    const leave = () => {
      inside = false;
    };
    const burst = (event: PointerEvent) => {
      if (!pausedRef.current && !(event.target as Element).closest("a,button"))
        boost = 1.6;
    };
    hero.addEventListener("pointermove", move);
    hero.addEventListener("pointerleave", leave);
    hero.addEventListener("pointerdown", burst);
    reduce.addEventListener("change", preference);
    document.addEventListener("visibilitychange", wake);
    wakeRef.current = wake;
    preference();
    setSupported(true);
    return () => {
      cancelAnimationFrame(raf);
      resize.disconnect();
      observer.disconnect();
      hero.removeEventListener("pointermove", move);
      hero.removeEventListener("pointerleave", leave);
      hero.removeEventListener("pointerdown", burst);
      reduce.removeEventListener("change", preference);
      document.removeEventListener("visibilitychange", wake);
      wakeRef.current = null;
      gl.deleteBuffer(buffer);
      gl.deleteProgram(program);
    };
  }, []);
  return (
    <>
      <canvas className="galaxy" ref={ref} aria-hidden="true" />
      {supported && (
        <button
          className="motion"
          aria-label={paused ? "Play hyperspace" : "Pause hyperspace"}
          onClick={() => {
            pausedRef.current = !paused;
            setPaused(!paused);
            wakeRef.current?.();
          }}
        >
          {paused ? <Play size={15} /> : <Pause size={15} />}
        </button>
      )}
    </>
  );
}
