# Adaptive engineering and evaluation review — beamng-soturine-chaos-randomizer

2026-12-15 | Documentary review / PROPOSED / tests NOT_RUN. Scope: repository entrypoint and open PR metadata; not a full source, runtime or security audit. No change to existing release/requirements.

## Observed baseline
README.md: BeamNG HUD mod, seeded vehicle randomization, Vehicle DNA, managed events/AI, transaction locks/cancellation/undo and split-screen ownership.

## Method selection and rationale
Use empirical game/runtime integration and characterization, property/state-model testing for ownership and DNA round-trip, selective TDD for deterministic transaction logic, visual/playtesting for experience. Version-aware native APIs and capability discovery, no universal engine rewrite.

## Candidate qualification scenarios
Same seed and compatible inputs reproduce the declared deterministic choice; incompatible DNA is explicit, canceled operation does not leave owned resources, and another local player's vehicle must remain untouched. Test against real supported BeamNG version; mock/native trace alone not enough for actual behavior. UI variations evaluated by interaction and accessibility, not exact screenshot.

## Boundaries and next evidence
Keep upstream native API/version constraints and existing release artifact checks. Only authorized isolated game sessions; no gameplay claims without measured native evidence. Preserve previous dogfood findings.

## Adaptive lifecycle decision
Before material discovery, development, audit, correction or promotion inspect actual code, requirements, tests, prior decisions and risk. Compare current approach, alternative approaches (including novel ones), hybrid and simplification/no change. Research up-to-date primary sources when it can change a material decision; record date/version, evidence, fit, cost and limitations; if unavailable or unauthorized say so. No fixed methodology registry, mandatory TDD or indiscriminate removal of deterministic checks. Audit whether tests protect a capability or essential contract; accept alternate valid solutions; preserve approved criteria/frozen regressions, test negative and benign controls, distinguish real execution from mock, and qualify the grader. Reassess when evidence changes. Use the smallest sufficient process; no new dependencies, universal gate or metric-count target. All proposed examples NOT_RUN.

## Research leads (recheck at adoption)
- https://standards.ieee.org/ieee/29119-4/7500/
- https://sigsim.acm.org/conf/pads/2026/blog/artifact-evaluation/

## Worked reproducibility and ownership qualification (NOT_RUN)

Review supported BeamNG version and current Vehicle DNA, transaction lock, cancellation and split-screen owners. Candidate fixture with two distinct fictional local vehicle handles, one approved seed and a compatible vehicle configuration: repeat with identical version/inputs and compare declared deterministic choices, not incidental engine state. A valid alternative randomization implementation may pass if the documented distribution/seed/ownership contract is met. Cancellation or incompatible DNA must preserve other player's vehicle and report partial/unknown effects honestly. Observe actual engine events and before/after owned resources; fake adapter only proves transaction contract. Compare current implementation and minimal correction before changing game interfaces. Record game build, addon SHA, seed/config, actual observations, UI latency and recovery; user playtest separate from deterministic controls. No live gameplay or release in this proposal. [ACM artifact evaluation](https://sigsim.acm.org/conf/pads/2026/blog/artifact-evaluation/).

### Auditoria de fitness arquitetural versus comportamento no jogo (2026-12-15)

Baseline `fccc561c84874e073796c61e05b13eca7b81e1a3`, 489 blobs. [tests/test_architecture.py](https://github.com/Soturine/beamng-soturine-chaos-randomizer/blob/fccc561c84874e073796c61e05b13eca7b81e1a3/tests/test_architecture.py) usa regex sobre require Lua, verifica módulos resolvidos e alcançáveis; teste de race generation checa substrings, bloco delimitado por funções e exatamente uma ocorrência de adapter.enterVehicle. São fitness checks estáticos do desenho atual, não execução BeamNG. Preservar identidade do veículo e isolamento de gravações como requisitos se confirmados no contrato; contagem textual não é por si só prova de um único efeito real.

**Hipótese a qualificar:** refatoração legítima pode alterar nome/forma de require ou bloco, mantendo as garantias; comentário ou trecho inalcançável pode satisfazer substring. Investigar os testes Lua e harness existentes antes de adicionar ou substituir regras. Comparar manter teste textual como trava de arquitetura, validação de grafo mais semântica, instrumentação do adapter, ou integração nativa; não eliminar guardas de foco enquanto não houver evidência equivalente.

Casos propostos: IDs distintos com gravação de background, falha na substituição de candidato e recuperação de foco, ausência de módulo realmente usado, chamada duplicada em runtime apesar de uma ocorrência textual, implementação alternativa que preserva identidade e efeito. Verificar observabilidade do estado, ownership e frame budget, não só strings. Diferenciar harness Lua/JS, package, benchmark e execução real de jogo; não inventar FPS ou compatibilidade. Experimentar seed controlada e diversidade de configurações dentro do jogo, reportando limitações. Pesquisar API BeamNG e ferramentas atuais quando mudar versão/arquitetura. Nenhum jogo, teste ou benchmark executado. NOT_RUN.
