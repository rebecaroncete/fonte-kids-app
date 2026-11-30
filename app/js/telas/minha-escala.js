// =====================================================================
// Tela: Minha escala (Fase 6 · 6C)   #/minha-escala
// Para a voluntária (o banco confere tudo):
//   • Próximas vagas: Ciente, "Não poderei" (libera a vaga e avisa a
//     liderança), "Adicionar à agenda" (.ics feito aqui no aparelho) e
//     quem serve junto.
//   • Prazos (30/11/2026): Ciente e "Não poderei" até 5 dias antes do culto
//     (culto no dia 7 → até o dia 2). "Não poderei" pede o motivo (vai para
//     a liderança); depois do prazo, só falando com a liderança. Aviso no
//     topo de cada escala ainda sem Ciente.
//   • Vagas abertas da escala publicada: "Quero esta vaga" (com
//     confirmação; travada se ela já serve naquele culto — manhã e noite
//     do mesmo dia pode).
//   • Indisponibilidade dos meses em que a liderança pediu (até publicar):
//     só os cultos preferidos dela e quantas vezes pode servir no mês.
//   • Fase 8: "Minhas preferências" (faixas de idade e cultos preferidos).
// =====================================================================
import { el, montar, aviso, carregando, menuAcoes, toast } from "../ui.js";
import { icone } from "../icones.js";
import { abrirJanela, campo } from "../janela.js";
import { minhaEscala, responderEscala, pegarVaga, minhaIndisponibilidade, salvarIndisponibilidade } from "../supabase.js";
import { janelaPreferencias } from "../preferencias-voluntaria.js";

export const layout = "padrao";
export const titulo = "Minha escala";

const FUSO = "America/Sao_Paulo";
const FUNCOES = { professora: "Professora(o)", auxiliar: "Auxiliar", reserva: "Reserva", lider_culto: "Líder do culto" };

let alvoTela = null;

function dataBr(iso) {
  const d = new Date(`${iso}T12:00:00`);
  const semana = d.toLocaleDateString("pt-BR", { timeZone: FUSO, weekday: "short" }).replace(".", "");
  const dia = d.toLocaleDateString("pt-BR", { timeZone: FUSO, day: "2-digit", month: "2-digit" });
  return `${semana.charAt(0).toUpperCase()}${semana.slice(1)} ${dia}`;
}

export async function render(alvo) {
  alvoTela = alvo;
  montar(alvo, carregando());
  await desenhar();
}

async function desenhar() {
  const r = await minhaEscala();
  if (!alvoTela?.isConnected) return;
  if (!r.ok) {
    montar(alvoTela, el("h1", { text: titulo }),
      aviso("atencao", r.erro === "Sem permissão" ? "Esta tela é para quem serve na escala do Fonte Kids." : r.erro));
    return;
  }
  const { minhas = [], abertas = [], pedidos = [] } = r.resultado || {};
  const partes = [el("h1", { text: titulo })];

  // escalas ainda sem "Ciente"
  for (const m of minhas.filter((x) => !x.cancelado && x.resposta !== "ciente")) {
    partes.push(avisoConfirmar(m));
  }

  // indisponibilidade pedida pela liderança (só responde quem tiver culto em que não pode)
  for (const p of pedidos) {
    const prazo = p.prazo ? `${p.prazo.slice(8, 10)}/${p.prazo.slice(5, 7)}` : null;
    partes.push(el("section", { class: p.respondeu ? "cartao cartao--compacto" : "cartao cartao--atencao cartao--compacto" },
      el("span", { class: "numero__icone" }, icone("calendario")),
      el("div", { class: "flex-1" }, el("strong", { text: `Indisponibilidade de ${p.nome_mes}` }), el("br"),
        el("span", { class: "suave", text: p.respondeu
          ? "Respondida. Dá para mudar até a escala sair."
          : `Tem algum culto em que não pode servir? Marque${prazo ? ` até ${prazo}` : ""}.` })),
      el("button", { class: p.respondeu ? "botao botao--secundario botao--pequeno" : "botao botao--primario botao--pequeno",
        type: "button", onclick: () => janelaIndisponibilidade(p.mes) }, p.respondeu ? "Mudar" : "Marcar")));
  }

  partes.push(el("div", { class: "secao-titulo" }, el("h2", { text: "Minhas próximas vagas" }),
    el("a", { href: "#/escala", text: "Escala completa" })));
  partes.push(minhas.length
    ? el("div", { class: "pendencias" }, minhas.map(itemMeu))
    : el("p", { class: "suave", text: "Você não está escalada nos próximos cultos." }));

  if (abertas.length) {
    partes.push(el("div", { class: "secao-titulo" }, el("h2", { text: "Vagas abertas" })),
      el("p", { class: "resumo-lista", text: "Quer ajudar? Pegue uma vaga e ela já fica sua." }),
      el("ul", { class: "lista-compacta" }, abertas.map(itemAberto)));
  }

  // Preferências (Fase 8): valem para as próximas escalas
  partes.push(el("section", { class: "cartao cartao--compacto mt-3" },
    el("span", { class: "numero__icone" }, icone("voluntaria")),
    el("div", { class: "flex-1" }, el("strong", { text: "Minhas preferências" }), el("br"),
      el("span", { class: "suave", text: "Faixas de idade e cultos em que prefere servir" })),
    el("button", { class: "botao botao--secundario botao--pequeno", type: "button", text: "Mudar",
      onclick: () => janelaPreferencias(null, desenhar) })));
  montar(alvoTela, partes);
}

const ddmm = (iso) => `${iso.slice(8, 10)}/${iso.slice(5, 7)}`;

/** Cartão do topo: "Você ainda não confirmou sua escala do dia X". */
function avisoConfirmar(m) {
  const vencido = !!m.prazo_vencido;
  return el("section", { class: vencido ? "cartao cartao--perigo cartao--compacto" : "cartao cartao--atencao cartao--compacto" },
    el("span", { class: "numero__icone" }, icone("calendario")),
    el("div", { class: "flex-1" },
      el("strong", { text: `Você ainda não confirmou sua escala do dia ${ddmm(m.data)}` }), el("br"),
      el("span", { class: vencido ? "texto-perigo" : "suave", text: vencido
        ? `O prazo era até ${ddmm(m.prazo)}. Confirme agora.`
        : `${m.hora} · ${m.sala}. Confirme até ${ddmm(m.prazo)}.` })),
    el("button", { class: "botao botao--primario botao--pequeno", type: "button", onclick: () => responder(m, "ciente") },
      icone("check"), "Ciente"));
}

function itemMeu(m) {
  const funcao = FUNCOES[m.funcao] || m.funcao;
  const ciente = m.resposta === "ciente";
  const vencido = !ciente && !!m.prazo_vencido;
  const colegas = (m.colegas || []).map((c) => `${c.nome} (${(FUNCOES[c.funcao] || c.funcao).toLowerCase()})`);
  return el("section", { class: "cartao" },
    el("div", { class: "linha linha--entre" },
      el("strong", { text: `${dataBr(m.data)} · ${m.hora}` }),
      m.cancelado ? el("span", { class: "etiqueta etiqueta--neutra", text: "Culto cancelado" })
        : el("span", { class: ciente ? "etiqueta etiqueta--sucesso" : vencido ? "etiqueta etiqueta--perigo" : "etiqueta etiqueta--laranja",
            text: ciente ? "Ciente" : vencido ? "Prazo vencido" : "Confirme" })),
    el("p", { class: "sem-margem mt-1", text: m.funcao === "lider_culto" ? `${m.culto} · ${funcao}` : `${m.culto} · ${m.sala} · ${funcao}` }),
    m.cobrindo_lider ? el("p", { class: "suave sem-margem mt-1", text: "Você vai conduzir a sala neste dia." }) : null,
    colegas.length ? el("p", { class: "suave sem-margem mt-1", text: `Junto com: ${colegas.join(", ")}` }) : null,
    m.cancelado || !m.prazo ? null : el("p", { class: vencido ? "texto-perigo sem-margem mt-1" : "suave sem-margem mt-1",
      text: ciente
        ? (m.pode_desistir ? `Se não puder ir, avise até ${ddmm(m.prazo)}.` : "Prazo para desistir encerrado. Imprevisto? Fale com a liderança.")
        : vencido ? `O prazo para confirmar era até ${ddmm(m.prazo)}.` : `Confirme até ${ddmm(m.prazo)}.` }),
    m.cancelado ? null : el("div", { class: "linha acoes-cartao" },
      ciente ? null : el("button", { class: "botao botao--primario botao--pequeno", type: "button", onclick: () => responder(m, "ciente") },
        icone("check"), "Ciente"),
      el("button", { class: "botao botao--secundario botao--pequeno", type: "button", onclick: () => baixarIcs(m) },
        icone("calendario"), "Adicionar à agenda"),
      menuAcoes([{ texto: "Não poderei", perigo: true, acao: () => naoPoderei(m) }], `Mais ações para ${dataBr(m.data)}`)));
}

function itemAberto(a) {
  const funcao = FUNCOES[a.funcao] || a.funcao;
  return el("li", {}, el("div", { class: "item-compacto" },
    el("span", { class: "item-compacto__texto" },
      el("span", { class: "item-compacto__nome", text: `${dataBr(a.data)} · ${a.hora}` }),
      el("span", { class: "item-compacto__linha", text: a.culto_ocupado ? `${a.sala} · ${funcao} · você já serve neste culto` : `${a.sala} · ${funcao}` })),
    a.culto_ocupado
      ? el("span", { class: "item-compacto__etiquetas" }, el("span", { class: "etiqueta etiqueta--neutra", text: "Já escalada neste culto" }))
      : el("button", { class: "botao botao--secundario botao--pequeno", type: "button", onclick: () => quero(a) }, "Quero")));
}

// ---------- Ações ----------

async function responder(m, resposta) {
  const r = await responderEscala(m.id, resposta);
  if (!r.ok) { toast("erro", r.erro); return; }
  toast("sucesso", "Obrigada! Marcado como ciente.");
  await desenhar();
}

function naoPoderei(m) {
  // menos de 5 dias para o culto: só com a liderança
  if (!m.pode_desistir) {
    abrirJanela({
      titulo: "Prazo para desistir encerrado",
      textoSalvar: "Entendi",
      semCancelar: true,
      conteudo: [
        el("p", { text: `Faltam menos de 5 dias para o culto de ${dataBr(m.data)} às ${m.hora}.` }),
        el("p", { text: "Para desistir desta vaga, entre em contato com a liderança do Fonte Kids." }),
      ],
      aoSalvar: async () => null,
    });
    return;
  }
  const motivo = el("textarea", { class: "entrada", rows: "3", maxlength: "500", required: true,
    placeholder: "Ex.: viagem, trabalho, saúde…" });
  abrirJanela({
    titulo: "Não poderei",
    textoSalvar: "Liberar a vaga",
    perigo: true,
    sucesso: "Vaga liberada. A liderança foi avisada.",
    conteudo: [
      el("p", { text: `Liberar sua vaga de ${dataBr(m.data)} às ${m.hora}?` }),
      el("p", { class: "suave", text: "A vaga fica aberta para outra pessoa e a liderança recebe o seu motivo." }),
      campo("Motivo da desistência", motivo, "Obrigatório. Só a liderança vê."),
    ],
    aoSalvar: async () => {
      const texto = motivo.value.trim();
      if (texto.length < 3) { motivo.focus(); return "Escreva o motivo da desistência."; }
      const r = await responderEscala(m.id, "recusado", texto);
      if (!r.ok) return r.erro;
      await desenhar();
      return null;
    },
  });
}

function quero(a) {
  const funcao = FUNCOES[a.funcao] || a.funcao;
  // prazo para desistir = 5 dias antes do culto
  const d = new Date(`${a.data}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - 5);
  const prazo = d.toISOString().slice(0, 10);
  const hoje = new Date().toLocaleDateString("en-CA", { timeZone: FUSO });
  abrirJanela({
    titulo: "Confirmar: quero esta vaga?",
    textoSalvar: "Sim, quero esta vaga",
    confirmacaoSegura: true,
    sucesso: "Vaga sua! A liderança foi avisada.",
    conteudo: [el("p", {}, el("strong", { text: `${dataBr(a.data)} às ${a.hora} · ${a.sala} · ${funcao}` })),
      el("p", { class: "suave", text: "Você entra já como Ciente." }),
      el("p", { class: "suave", text: prazo >= hoje
        ? `Se depois não puder ir, dá para desistir pelo app até ${ddmm(prazo)}.`
        : "Faltam menos de 5 dias: depois de pegar, para desistir só falando com a liderança." })],
    aoSalvar: async () => {
      const r = await pegarVaga(a.id);
      if (!r.ok) return r.erro;
      await desenhar();
      return null;
    },
  });
}

async function janelaIndisponibilidade(mes) {
  const r = await minhaIndisponibilidade(mes);
  if (!r.ok) { toast("erro", r.erro); return; }
  const x = r.resultado || {};
  const prazo = x.prazo ? ` até ${x.prazo.slice(8, 10)}/${x.prazo.slice(5, 7)}` : "";
  // quantas vezes pode servir neste mês (vazio = o de sempre)
  const padrao = x.teto_padrao ?? 3;
  const teto = el("select", { class: "entrada" },
    el("option", { value: "", text: `O de sempre (até ${padrao} ${padrao === 1 ? "vez" : "vezes"})` }),
    Array.from({ length: 11 }, (_, n) => el("option", { value: String(n),
      text: n === 0 ? "Não posso servir neste mês" : `Até ${n} ${n === 1 ? "vez" : "vezes"}` })));
  teto.value = x.teto === null || x.teto === undefined ? "" : String(x.teto);
  const caixas = (x.cultos || []).map((c) => {
    const caixa = el("input", { type: "checkbox", value: c.id });
    caixa.checked = !!c.indisponivel;
    return el("label", { class: "marcar" }, caixa, `${dataBr(c.data)} · ${c.hora} · ${c.nome}`);
  });
  const lista = caixas.length ? el("div", { class: "mt-2" }, caixas) : el("p", { class: "suave", text: "Nenhum culto neste mês." });
  const atualizar = () => { lista.hidden = teto.value === "0"; };
  teto.addEventListener("change", atualizar);
  atualizar();
  abrirJanela({
    titulo: `Indisponibilidade – ${x.nome_mes}`,
    sucesso: "Indisponibilidade salva. Obrigada!",
    conteudo: [
      el("p", { class: "suave", text: `Responda${prazo}. Se puder em todos os seus cultos, não precisa fazer nada.` }),
      campo(`Quantas vezes pode servir em ${x.nome_mes}?`, teto),
      el("p", { class: "sem-margem", text: "Marque os cultos em que você NÃO pode servir:" }),
      lista,
    ],
    aoSalvar: async () => {
      const ids = teto.value === "0" ? [] : caixas.map((l) => l.querySelector("input")).filter((c) => c.checked).map((c) => c.value);
      const res = await salvarIndisponibilidade(x.mes, ids, teto.value === "" ? null : Number(teto.value));
      if (!res.ok) return res.erro;
      await desenhar();
      return null;
    },
  });
}

// ---------- .ics (feito no aparelho, sem enviar nada) ----------

function baixarIcs(m) {
  // São Paulo não tem horário de verão desde 2019: UTC−3
  const inicio = new Date(`${m.data}T${m.horario}:00-03:00`);
  const fim = new Date(inicio.getTime() + 2 * 60 * 60 * 1000);
  const utc = (d) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
  const esc = (t) => String(t).replace(/[\\;,]/g, (c) => `\\${c}`).replace(/\n/g, "\\n");
  const funcao = FUNCOES[m.funcao] || m.funcao;
  const titulo = `Fonte Kids · ${funcao}`;
  const descricao = m.funcao === "lider_culto" ? `${m.culto} · ${funcao}` : `${m.culto} · ${m.sala} · ${funcao}`;
  const linhas = [
    "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Fonte Kids//Escala//PT", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
    "BEGIN:VEVENT",
    `UID:${m.id}@fonte-kids`,
    `DTSTAMP:${utc(new Date())}`,
    `DTSTART:${utc(inicio)}`,
    `DTEND:${utc(fim)}`,
    `SUMMARY:${esc(titulo)}`,
    `DESCRIPTION:${esc(descricao)}`,
    "BEGIN:VALARM", "TRIGGER:-PT2H", "ACTION:DISPLAY", `DESCRIPTION:${esc(titulo)}`, "END:VALARM",
    "END:VEVENT", "END:VCALENDAR",
  ];
  const blob = new Blob([linhas.join("\r\n") + "\r\n"], { type: "text/calendar;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = el("a", { href: url, download: `fonte-kids-${m.data}.ics` });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 10000);
}
