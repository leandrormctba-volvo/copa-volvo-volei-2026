// Partes comuns das páginas de fotos (equipe.html e finais.html):
// galeria, senha, foto ampliada e "Encontrar minhas fotos".
// A página precisa ter: <div id="jogos">, <div id="aviso"> e o bloco da foto ampliada.

// Endereço de imagens do Google que aguenta muitas fotos de uma vez
// (o "drive.google.com/thumbnail" bloqueia depois das primeiras fotos)
const celular   = matchMedia("(max-width: 600px)").matches;
const miniatura = id => "https://lh3.googleusercontent.com/d/" + id + "=w" + (celular ? 320 : 480);
const grande    = id => "https://lh3.googleusercontent.com/d/" + id + "=w" + (celular ? 1200 : 2000);
const reserva   = id => "https://drive.google.com/thumbnail?id=" + id + "&sz=w400";
const download  = id => "https://drive.google.com/uc?export=download&id=" + id;

const VERSAO = 14;   // aumente quando rodar atualizar-fotos.ps1 de novo
const params = new URLSearchParams(location.search);
const aviso = document.getElementById("aviso");
const areaJogos = document.getElementById("jogos");
let todas = [];   // fotos na tela, para navegar na foto ampliada
let atual = 0;

function mostrarAviso(texto) { aviso.textContent = texto; aviso.hidden = false; }

// Se a foto falhar, tenta de novo (até 3 vezes) e depois usa o endereço reserva
function carregarFoto(img, id) {
  let tentativas = 0;
  img.onerror = () => {
    tentativas++;
    if (tentativas <= 3) setTimeout(() => { img.src = miniatura(id) + "?t=" + tentativas; }, 800 * tentativas);
    else if (tentativas === 4) img.src = reserva(id);
  };
  img.referrerPolicy = "no-referrer";   // o Google entrega as fotos com mais facilidade assim
  img.src = miniatura(id);
}

// Nomes oficiais das duas equipes (ex.: "GS x AVALANCHE")
function nomeDoJogo(jogo) {
  const times = EQUIPES.filter(e => jogoDaEquipe(jogo.nome, e)).map(e => e.nome);
  return times.length === 2 ? times.join(" x ") : jogo.nome.replace(/^jog\w* \d+\s*/i, "");
}

// ---------- SENHA ----------
function base64(t) { return Uint8Array.from(atob(t), c => c.charCodeAt(0)); }

async function destrancar(senha, p) {
  const material = await crypto.subtle.importKey("raw",
    new TextEncoder().encode(senha.trim().toLowerCase()), "PBKDF2", false, ["deriveKey"]);
  const chave = await crypto.subtle.deriveKey(
    { name: "PBKDF2", salt: base64(p.sal), iterations: p.iter, hash: "SHA-256" },
    material, { name: "AES-CBC", length: 256 }, false, ["decrypt"]);
  const aberto = await crypto.subtle.decrypt({ name: "AES-CBC", iv: base64(p.iv) }, chave, base64(p.dados));
  return JSON.parse(new TextDecoder().decode(aberto));   // senha errada cai no "catch"
}

function lerSessao(chave) { try { return JSON.parse(sessionStorage.getItem(chave)); } catch (e) { return null; } }
function gravarSessao(chave, valor) { try { sessionStorage.setItem(chave, JSON.stringify(valor)); } catch (e) {} }

// Mostra a caixa de senha. "tentar(senha)" devolve os dados ou dá erro se a senha estiver errada.
function caixaDeSenha(texto, tentar, aoAbrir) {
  const caixa = document.createElement("form");
  caixa.className = "caixa-senha";
  caixa.innerHTML = `
    <div class="cadeado" aria-hidden="true">🔒</div>
    <h2>Fotos protegidas</h2>
    <p></p>
    <input type="password" autocomplete="off" autocapitalize="none" placeholder="Senha" required>
    <button type="submit">Entrar</button>
    <p class="erro" hidden>Senha incorreta. Tente de novo.</p>`;
  caixa.querySelector("p").textContent = texto;
  areaJogos.appendChild(caixa);
  const campo = caixa.querySelector("input");
  const botao = caixa.querySelector("button");
  const erro = caixa.querySelector(".erro");
  campo.focus();

  caixa.addEventListener("submit", async e => {
    e.preventDefault();
    botao.disabled = true; botao.textContent = "Abrindo...";
    erro.hidden = true;
    try {
      const dados = await tentar(campo.value);
      caixa.remove();
      aoAbrir(dados);
    } catch (falha) {
      erro.hidden = false;
      caixa.classList.remove("tremer"); void caixa.offsetWidth; caixa.classList.add("tremer");
      campo.select();
    }
    botao.disabled = false; botao.textContent = "Entrar";
  });
}

// ---------- GALERIA ----------
// Monta a grade de fotos (cada uma com botão de baixar e toque para ampliar)
function criarGaleria(ids, nome) {
  const galeria = document.createElement("div");
  galeria.className = "galeria";
  ids.forEach(id => {
    const indice = todas.length;
    todas.push(id);
    const card = document.createElement("div");
    card.className = "foto";

    const img = document.createElement("img");
    img.loading = "lazy";
    img.alt = nome + " – foto " + (indice + 1);
    img.onclick = () => abrir(indice);
    carregarFoto(img, id);

    const botao = document.createElement("a");
    botao.className = "baixar";
    botao.href = download(id);
    botao.target = "_blank";
    botao.rel = "noopener";
    botao.textContent = "⬇ Baixar";

    card.append(img, botao);
    galeria.appendChild(card);
  });
  return galeria;
}

// Seção com título "NOME · N fotos" e a galeria
function secaoDeFotos(titulo, ids) {
  const secao = document.createElement("section");
  secao.className = "jogo";
  const h2 = document.createElement("h2");
  h2.textContent = titulo + " ";
  const qtd = document.createElement("small");
  qtd.textContent = "· " + ids.length + " fotos";
  h2.appendChild(qtd);
  secao.appendChild(h2);
  todas = [];
  secao.appendChild(criarGaleria(ids, titulo));
  return secao;
}

// ---------- ENCONTRAR MINHAS FOTOS (reconhecimento facial) ----------
// A selfie é analisada só no aparelho da pessoa: não é enviada nem guardada.
// Os "rostos" de cada foto (128 números por rosto) vêm trancados junto com as fotos.
const FACE_API = "https://cdn.jsdelivr.net/npm/@vladmandic/face-api@1.7.14/dist/face-api.js";
const MODELOS  = "https://cdn.jsdelivr.net/npm/@vladmandic/face-api@1.7.14/model/";
const LIMIAR_CERTO = 0.55;    // abaixo disso: é a pessoa
const LIMIAR_TALVEZ = 0.62;   // entre os dois: "fotos parecidas"
let modelosProntos = null;

function prepararModelos() {
  if (!modelosProntos) modelosProntos = new Promise((ok, falha) => {
    const s = document.createElement("script");
    s.src = FACE_API;
    s.onload = ok;
    s.onerror = () => falha(new Error("sem internet"));
    document.head.appendChild(s);
  }).then(() => Promise.all([
    faceapi.nets.tinyFaceDetector.loadFromUri(MODELOS),
    faceapi.nets.faceLandmark68Net.loadFromUri(MODELOS),
    faceapi.nets.faceRecognitionNet.loadFromUri(MODELOS),
  ]));
  return modelosProntos;
}

async function rostoDaSelfie(arquivo) {
  const bmp = await createImageBitmap(arquivo);
  const escala = Math.min(1, 1024 / Math.max(bmp.width, bmp.height));
  const c = document.createElement("canvas");
  c.width = Math.round(bmp.width * escala); c.height = Math.round(bmp.height * escala);
  c.getContext("2d").drawImage(bmp, 0, 0, c.width, c.height);
  let achados = [];
  for (const tam of [416, 608, 320]) {
    achados = await faceapi.detectAllFaces(c, new faceapi.TinyFaceDetectorOptions({ inputSize: tam, scoreThreshold: 0.35 }))
                           .withFaceLandmarks().withFaceDescriptors();
    if (achados.length) break;
  }
  if (!achados.length) return null;
  achados.sort((a, b) => b.detection.box.area - a.detection.box.area);   // o maior rosto da foto
  return achados[0].descriptor;
}

function procurar(descritor, jogos) {
  const res = [];
  jogos.forEach(jogo => {
    const rostos = jogo.rostos || {};
    jogo.fotos.forEach(id => {
      if (!rostos[id]) return;
      const v = new Int8Array(base64(rostos[id]).buffer);
      let menor = 9;
      for (let k = 0; k + 128 <= v.length; k += 128) {
        let soma = 0;
        for (let i = 0; i < 128; i++) { const d = descritor[i] - v[k + i] / 400; soma += d * d; }
        if (soma < menor) menor = soma;
      }
      menor = Math.sqrt(menor);
      if (menor < LIMIAR_TALVEZ) res.push({ id, dist: menor });
    });
  });
  return res.sort((a, b) => a.dist - b.dist);
}

// Caixa "Encontrar minhas fotos". "voltar()" redesenha a tela anterior à busca.
function criarBusca(jogos, voltar, textoVoltar) {
  const caixa = document.createElement("section");
  caixa.className = "busca-rosto";
  caixa.innerHTML = `
    <div class="busca-texto">
      <strong>📸 Encontrar minhas fotos</strong>
      <span>Tire uma selfie ou escolha uma foto sua e veja em quais fotos você aparece.</span>
    </div>
    <button type="button">Procurar com selfie</button>
    <input type="file" accept="image/*" hidden>
    <p class="busca-status" hidden></p>
    <small class="busca-privacidade">🔒 Sua foto é analisada só no seu aparelho. Ela não é enviada nem guardada.</small>`;
  const botao = caixa.querySelector("button");
  const arquivo = caixa.querySelector("input");
  const status = caixa.querySelector(".busca-status");
  const dizer = t => { status.textContent = t; status.hidden = false; };

  botao.onclick = () => { prepararModelos().catch(() => {}); arquivo.click(); };
  arquivo.onchange = async () => {
    const f = arquivo.files[0];
    arquivo.value = "";
    if (!f) return;
    botao.disabled = true;
    try {
      dizer("Preparando o reconhecimento (só demora na primeira vez)...");
      await prepararModelos();
      dizer("Procurando o seu rosto na selfie...");
      const descritor = await rostoDaSelfie(f);
      if (!descritor) { dizer("Não encontrei um rosto nessa foto. Tente uma selfie de frente, com boa luz."); return; }
      dizer("Comparando com as fotos...");
      await new Promise(r => setTimeout(r));
      mostrarResultado(procurar(descritor, jogos), voltar, textoVoltar);
    } catch (e) {
      modelosProntos = null;
      dizer("Não foi possível fazer a busca agora. Confira a internet e tente de novo.");
    } finally {
      botao.disabled = false;
    }
  };
  return caixa;
}

function mostrarResultado(resultado, voltar, textoVoltar) {
  const certas = resultado.filter(r => r.dist < LIMIAR_CERTO).map(r => r.id);
  const talvez = resultado.filter(r => r.dist >= LIMIAR_CERTO).map(r => r.id);
  areaJogos.innerHTML = "";
  todas = [];

  const secao = document.createElement("section");
  secao.className = "jogo";
  const titulo = document.createElement("h2");
  titulo.textContent = "Suas fotos ";
  const qtd = document.createElement("small");
  qtd.textContent = "· " + certas.length + (certas.length === 1 ? " foto" : " fotos");
  titulo.appendChild(qtd);
  secao.appendChild(titulo);

  const nota = document.createElement("p");
  nota.className = "busca-nota";
  nota.textContent = certas.length
    ? "O reconhecimento pode deixar passar algumas fotos. Veja também a galeria completa."
    : "Não encontrei fotos com o seu rosto. Tente outra selfie (de frente e com boa luz) ou veja a galeria completa.";
  secao.appendChild(nota);
  if (certas.length) secao.appendChild(criarGaleria(certas, "Suas fotos"));

  const volta = document.createElement("button");
  volta.type = "button";
  volta.className = "botao-secundario";
  volta.textContent = textoVoltar || "← Voltar";
  volta.onclick = () => { areaJogos.innerHTML = ""; voltar(); scrollTo(0, 0); };

  if (talvez.length) {
    const mais = document.createElement("button");
    mais.type = "button";
    mais.className = "botao-secundario";
    mais.textContent = "Ver mais " + talvez.length + " fotos parecidas";
    mais.onclick = () => {
      mais.remove();
      const t2 = document.createElement("h2");
      t2.textContent = "Fotos parecidas ";
      const q2 = document.createElement("small");
      q2.textContent = "· confira se é você";
      t2.appendChild(q2);
      secao.insertBefore(t2, volta);
      secao.insertBefore(criarGaleria(talvez, "Fotos parecidas"), volta);
    };
    secao.appendChild(mais);
  }
  secao.appendChild(volta);

  areaJogos.appendChild(secao);
  scrollTo(0, 0);
}

// ---------- FOTO AMPLIADA ----------
const ampliada = document.getElementById("ampliada");
const fotoGrande = document.getElementById("foto-grande");
const baixarGrande = document.getElementById("baixar-grande");

function abrir(i) {
  atual = (i + todas.length) % todas.length;
  fotoGrande.referrerPolicy = "no-referrer";
  fotoGrande.src = grande(todas[atual]);
  baixarGrande.href = download(todas[atual]);
  ampliada.hidden = false;
}
function fechar() { ampliada.hidden = true; fotoGrande.src = ""; }

document.getElementById("fechar").onclick = fechar;
document.getElementById("anterior").onclick = e => { e.stopPropagation(); abrir(atual - 1); };
document.getElementById("proxima").onclick = e => { e.stopPropagation(); abrir(atual + 1); };
ampliada.onclick = e => { if (e.target === ampliada) fechar(); };
document.addEventListener("keydown", e => {
  if (ampliada.hidden) return;
  if (e.key === "Escape") fechar();
  if (e.key === "ArrowLeft") abrir(atual - 1);
  if (e.key === "ArrowRight") abrir(atual + 1);
});

// No celular: arrastar o dedo para o lado troca de foto na foto ampliada
let inicioX = null;
ampliada.addEventListener("touchstart", e => { inicioX = e.touches[0].clientX; }, { passive: true });
ampliada.addEventListener("touchend", e => {
  if (inicioX === null) return;
  const dx = e.changedTouches[0].clientX - inicioX;
  inicioX = null;
  if (Math.abs(dx) > 50) abrir(atual + (dx < 0 ? 1 : -1));
});
