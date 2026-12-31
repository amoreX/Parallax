const $ = (selector) => document.querySelector(selector);
const installDialog = $("dialog"),
  art = $("#art");
const reduced = matchMedia("(prefers-reduced-motion: reduce)");
const touch = matchMedia("(pointer: coarse)");
const copyButton = $(".agent");
const copyLabel = $(".agent span");
const description = $("#agent-details");
const defaultDescription = description.textContent;
const promptText = $("textarea");

$(".get").onclick = () => {
  copyLabel.textContent = "Copy prompt for agent";
  description.textContent = defaultDescription;
  promptText.hidden = true;
  $("details").open = false;
  installDialog.showModal();
  installDialog.scrollTop = 0;
};
$(".close").onclick = () => installDialog.close();
installDialog.onclick = (event) => {
  if (event.target === installDialog) installDialog.close();
};
copyButton.onclick = async () => {
  try {
    await navigator.clipboard.writeText(promptText.value);
    copyLabel.textContent = "Prompt copied";
    description.textContent = "Copied. Paste it into your coding agent on your Mac.";
    promptText.hidden = true;
  } catch {
    description.textContent = "Select and copy the prompt below, then paste it into your agent.";
    promptText.hidden = false;
    promptText.focus();
    promptText.select();
  }
};

// Displace a grid using the depth map estimated by the Mac app.
function surface(root, nu, nv, vertex, fragment) {
  const canvas = document.createElement("canvas");
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: false, depth: true });
  if (!gl) return null;
  const program = gl.createProgram();
  function compile(type, code) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, "#version 300 es\nprecision highp float;\n" + code);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  compile(gl.VERTEX_SHADER, vertex);
  compile(gl.FRAGMENT_SHADER, fragment);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  const indices = new Uint32Array(nu * nv * 6);
  for (let j = 0, k = 0; j < nv; j++)
    for (let i = 0; i < nu; i++) {
      const a = j * (nu + 1) + i,
        b = a + nu + 1;
      indices[k++] = a;
      indices[k++] = a + 1;
      indices[k++] = b;
      indices[k++] = b;
      indices[k++] = a + 1;
      indices[k++] = b + 1;
    }
  const elements = gl.createBuffer();
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, elements);
  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, indices, gl.STATIC_DRAW);
  gl.enable(gl.DEPTH_TEST);
  gl.depthFunc(gl.LEQUAL);
  const uniform = (name) => gl.getUniformLocation(program, name);
  const size = uniform("size"),
    aim = uniform("aim");
  gl.uniform2i(uniform("grid"), nu, nv);
  const textures = [];
  const reveal = uniform("reveal"),
    opening = uniform("opening"),
    pixels = uniform("pixels");
  root.append(canvas);
  return {
    texture(unit, name, image) {
      const map = (textures[unit] ||= gl.createTexture());
      gl.activeTexture(gl.TEXTURE0 + unit);
      gl.bindTexture(gl.TEXTURE_2D, map);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      if (name === "depth") {
        gl.generateMipmap(gl.TEXTURE_2D);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      }
      gl.uniform1i(uniform(name), unit);
    },
    resize(w, h, dpr) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform2f(size, w, h);
      gl.uniform2f(pixels, canvas.width, canvas.height);
    },
    draw(x, y, focus, aperture, progress) {
      gl.uniform2fv(reveal, focus);
      gl.uniform2f(opening, aperture, progress);
      gl.uniform2f(aim, x, y);
      gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.drawElements(gl.TRIANGLES, indices.length, gl.UNSIGNED_INT, 0);
    },
  };
}
const photoVert = `
uniform ivec2 grid;
uniform vec2 size, aim;

vec2 point() {
 int row=grid.x+1;
 return vec2(gl_VertexID%row,gl_VertexID/row)/vec2(grid);
}
uniform sampler2D depth;
out vec2 coords;
void main(){
  coords=point();
  // Smooth the displacement field at silhouettes. Keep the photograph sharp.
  vec2 texel=1./vec2(textureSize(depth,0));
  float near=0.;
  for(int i=-1;i<=1;i++)for(int j=-1;j<=1;j++){
    vec2 k=vec2(i,j);
    near+=textureLod(depth,coords+k*texel*10.,3.65).r*
          (i==0?.5:.25)*(j==0?.5:.25);
  }
  vec2 offset=(.39-near)*aim*vec2(.119,.079);
  // Frame the summit inside the lens at rest. On phones it sits below the type.
  bool phone=size.x<=720.;
  float width=phone?max(size.x*1.1,size.y*1.2):max(size.x*.82,size.y*1.38);
  vec2 framing=vec2(width,width/1.5)/size;
  vec2 center=phone?vec2(.50,.64+.08*(1.-smoothstep(586.,720.,size.y))):vec2(.763,.422);
  vec2 pos=2.*(center-.5+(coords-vec2(.56,.29))*framing)+offset;
  gl_Position=vec4(pos.x,-pos.y,.5-near,1.);
}
`;
// Dither in screen space so the ink stays registered while the landscape moves.
const photoFrag = `
uniform sampler2D photo,depth;
uniform vec2 size,pixels,reveal,opening;
in vec2 coords;
out vec4 color;
const int bayer[16]=int[16](0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5);
float noise(vec2 p){
  vec3 q=fract(p.xyx*.1031);
  q+=dot(q,q.yzx+33.33);
  return fract((q.x+q.y)*q.z);
}
void main(){
  vec2 uv=gl_FragCoord.xy/pixels;
  uv.y=1.-uv.y;
  vec2 p=uv*size;
  bool phone=size.x<=720.;
  vec3 source=texture(photo,coords).rgb;
  float light=dot(source,vec3(.28,.59,.13));
  float scale=max(1.,round(pixels.x/size.x*1.04));
  ivec2 cell=ivec2(gl_FragCoord.xy/scale);
  float ordered=(float(bayer[(cell.y%4)*4+(cell.x%4)])+.5)/16.;
  float grit=noise(vec2(cell));
  float threshold=mix(ordered,grit,.42);
  vec3 paper=vec3(246.,244.,236.)/255.;
  vec3 ink=vec3(.085,.083,.07);
  float altitude=texture(depth,coords).r;
  float mountains=smoothstep(.008,.12,altitude);
  // Keep the dither clear of the title and download button.
  float fog=phone?smoothstep(.49,.615,uv.y):smoothstep(.45,.58,uv.x+.03*uv.y);
  fog*=smoothstep(.0,.14,coords.x)*smoothstep(.0,.09,coords.y);
  float density=fog*mix(.082*(1.-light),.95-smoothstep(.035,.47,light)*.92,mountains);
  density*=smoothstep(.0,.14,coords.y);
  // Let the ink develop outwards from the peak. Fixed noise keeps each emerging dot stable.
  if(opening.y<1.){
    vec2 origin=phone?vec2(.53,.64):vec2(.763,.424);
    float distanceFromPeak=length(p-origin*size)/length(size*vec2(.57,.64));
    float front=opening.y*1.36-distanceFromPeak;
    density*=smoothstep(-.04,.32,front+.08*(grit-.5));
  }
  float amount=1.-smoothstep(opening.x-1.,opening.x,length(p-reveal*size));
  amount*=smoothstep(.0,.025,min(coords.x,coords.y));
  vec3 printColor=mix(paper,ink,step(threshold,density));
  color=vec4(mix(printColor,source,amount),1.);
}`;

// Without WebGL, dither once per scene and move only the color clip.
function flatPrint(root) {
  const mono = document.createElement("canvas");
  const color = document.createElement("canvas");
  root.append(mono, color);
  const ctx = mono.getContext("2d", { willReadFrequently: true });
  let photo;
  function paint() {
    if (!photo) return;
    const w = mono.width,
      h = mono.height;
    const phone = width <= 720;
    const span = phone ? Math.max(w * 1.1, h * 1.2) : Math.max(w * 0.82, h * 1.38);
    ctx.fillStyle = "#f6f4ec";
    ctx.fillRect(0, 0, w, h);
    ctx.drawImage(
      photo,
      (phone ? 0.5 : 0.763) * w - 0.56 * span,
      (phone ? 0.64 + 0.08 * clamp((720 - height) / 134, 0, 1) : 0.422) * h - (0.29 * span) / 1.5,
      span,
      span / 1.5,
    );
    color.getContext("2d").drawImage(mono, 0, 0);
    const image = ctx.getImageData(0, 0, w, h);
    const data = image.data;
    const grid = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5];
    for (let y = 0; y < h; y++)
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        const light = (data[i] + 2 * data[i + 1] + data[i + 2]) / 650;
        const ink = light < (grid[(y % 4) * 4 + (x % 4)] + 0.5) / 16;
        data[i] = ink ? 22 : 246;
        data[i + 1] = ink ? 21 : 244;
        data[i + 2] = ink ? 18 : 236;
        data[i + 3] = 255 * Math.max(0, Math.min(1, phone ? (y / h - 0.49) / 0.13 : (x / w - 0.43) / 0.15));
      }
    ctx.putImageData(image, 0, 0);
  }
  return {
    resize(w, h) {
      const scale = Math.min(1, 1600 / w);
      mono.width = color.width = Math.round(w * scale);
      mono.height = color.height = Math.round(h * scale);
      paint();
    },
    texture(unit, name, image) {
      if (unit === 0) {
        photo = image;
        paint();
      }
    },
    draw(x, y, focus, aperture, progress) {
      mono.style.clipPath =
        progress === 1
          ? "none"
          : `circle(${progress * Math.hypot(width, height)}px at ${width <= 720 ? "53% 64%" : "76.3% 42.4%"})`;
      color.style.clipPath = `circle(${aperture}px at ${focus[0] * 100}% ${focus[1] * 100}%)`;
    },
  };
}

function renderer() {
  try {
    const mesh = surface(art, 228, 152, photoVert, photoFrag);
    if (mesh) return mesh;
  } catch (error) {
    console.warn("Using the flat landscape", error);
  }
  return flatPrint(art);
}

const finder = $(".finder");
const mesh = renderer();
const marker = document.createElement("div");
marker.className = "marker";
marker.hidden = true;
art.append(marker);
let loaded = false;
async function loadImage(src) {
  const image = new Image();
  image.src = src;
  await image.decode();
  return image;
}
async function loadRidge() {
  try {
    const [photo, depth] = await Promise.all([
      loadImage("assets/ridge.jpg"),
      loadImage("assets/ridge-depth.png"),
    ]);
    mesh.texture(0, "photo", photo);
    mesh.texture(1, "depth", depth);
    loaded = true;
    wake();
  } catch {
    finder.remove();
    $(".hint").hidden = true;
  }
}

let width, height, radius, minY;
let focus, target;
let frame = 0,
  last = 0;
let x = 0,
  y = 0,
  toX = 0,
  toY = 0;
function wake() {
  if (loaded && !frame) frame = requestAnimationFrame(draw);
}
// Only run the entrance on the first decoded frame, never on resize or recenter.
let startedAt;
let revealed = false;
function draw(time) {
  frame = 0;
  const dt = Math.min(60, time - last || 16);
  last = time;
  function smooth(value, goal, tau) {
    if (reduced.matches || Math.abs(value - goal) < 0.0004) return goal;
    wake();
    return goal + (value - goal) * Math.exp(-dt / tau);
  }
  x = smooth(x, toX, 90);
  y = smooth(y, toY, 90);
  focus[0] = smooth(focus[0], target[0], 65);
  focus[1] = smooth(focus[1], target[1], 65);
  if (startedAt === undefined) {
    finder.remove();
    marker.hidden = false;
    startedAt = time;
  }
  const progress = reduced.matches || revealed ? 1 : Math.min(1, (time - startedAt) / 800);
  revealed = progress === 1;
  if (!revealed) wake();

  // A single radius drives the crosshairs and the color aperture on both renderers.
  const remaining = Math.pow(Math.max(0, 1 - progress / 0.88), 3);
  const aperture = radius - (radius - 22) * remaining;
  const position = `translate3d(${focus[0] * width}px, ${focus[1] * height}px, 0) translate(-50%, -50%)`;
  marker.style.transform =
    position + (remaining ? ` scale(${aperture / radius}) rotate(${-90 * remaining}deg)` : "");
  mesh.draw(x, y, focus, aperture, progress);
}
const clamp = (n, min, max) => Math.min(max, Math.max(min, n));
function aim(u, v) {
  toX = clamp(u * 2 - 1, -1, 1);
  toY = clamp(v * 2 - 1, -1, 1);
  // Keep the lens on the print and clear of the text.
  target =
    width <= 720
      ? [clamp(u, 0.08, 0.92), clamp(v, minY, 0.92)]
      : [clamp(u, 0.6, 0.975), clamp(v, 0.41, 0.94)];
  wake();
}
function reset() {
  toX = toY = 0;
  target = width <= 720 ? [0.53, Math.max(0.64, minY)] : [0.763, 0.424];
  wake();
}
function resize() {
  width = art.clientWidth;
  height = art.clientHeight;
  mesh.resize(width, height, Math.min(devicePixelRatio, 2, 2450 / width));
  radius = width <= 720 ? Math.min(width * 0.257, height * 0.165) : Math.min(width * 0.147, height * 0.235);
  const copy = $(".copy");
  minY = Math.max(0.62, (copy.offsetTop + copy.offsetHeight + radius + 22) / height);
  marker.style.width = 2 * radius + "px";
  reset();
  focus = [...target];
}
function point(event) {
  if (installDialog.open || !event.isPrimary || reduced.matches || event.target.closest("button,a,header"))
    return;
  const box = art.getBoundingClientRect();
  aim((event.clientX - box.left) / width, (event.clientY - box.top) / height);
}
addEventListener("pointermove", point, { passive: true });
addEventListener("pointerdown", point, { passive: true });
document.documentElement.addEventListener("pointerleave", (event) => {
  if (event.pointerType === "mouse") reset();
});
addEventListener("keydown", (event) => {
  if (installDialog.open || event.altKey || event.metaKey || event.ctrlKey) return;
  const delta = {
    ArrowLeft: [-0.075, 0],
    ArrowRight: [0.075, 0],
    ArrowUp: [0, -0.075],
    ArrowDown: [0, 0.075],
  }[event.key];
  if (delta) {
    event.preventDefault();
    aim(target[0] + delta[0], target[1] + delta[1]);
  }
  if (event.key === "Escape") reset();
});
function updateMotion() {
  $(".hint span").textContent = reduced.matches
    ? "Use arrow keys to explore"
    : touch.matches
      ? "Drag to explore"
      : "Move to explore";
  reset();
}
reduced.addEventListener("change", updateMotion);
resize();
const observer = new ResizeObserver(resize);
observer.observe(art);
observer.observe($(".copy"));
updateMotion();
loadRidge();
