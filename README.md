# Turma em Jogo — professora Ana Paula

Aplicação mobile-first para administrar turmas, alunos, pontos, vistos QR e resgates. O sistema **não mostra cadastros demonstrativos como se fossem reais**: sem Supabase, a tela inicial pede configuração e não armazena dados de estudantes.

## Arquitetura

- React, Vite, TypeScript, Tailwind CSS e Lucide.
- Supabase Auth para professora e sessões anônimas vinculadas a código/PIN para alunos.
- PostgreSQL com RLS; funções SQL transacionais protegem saldo, registros em lote, resgates e vistos.
- Edge Functions: `setup-teacher` provisiona a primeira conta com um segredo de instalação; `record-checkin` registra vistos após autenticar a professora.
- ZXing lê QRs depois que a pessoa toca em **Ativar câmera**. QRs contêm somente o UUID aleatório do aluno; para login, ainda é exigido PIN.
- PWA instalável com manifesto, ícones próprios 192/512/maskable, instalação guiada no Chrome, atualização do service worker e página offline. O cache contém somente o shell e arquivos estáticos do próprio app; APIs, autenticação, dados privados e Storage nunca são armazenados pelo service worker.
- Identidade visual original em SVG: livro aberto, estrela e bandeira; mascotes e veículos vetoriais próprios para a Corrida Maluca.
- Minhas Leituras e Corrida Maluca usam armazenamento privado, RLS, avaliações transacionais, pontos na mesma carteira, checkpoints e progresso individual.
- Aulas em vídeo, biblioteca por turma, quizzes e desafios matemáticos configuráveis; respostas corretas ficam em tabela privada e a pontuação é atribuída no banco sem duplicidade.
- Cartões QR individuais imprimíveis com nome de exibição, avatar, turma e marca da professora. O QR contém somente o identificador aleatório e pode ser reimpresso sem redefinir o PIN.
- PIN de aluno numérico com seis dígitos; a senha é guardada como hash BCrypt. PINs já cadastrados no formato anterior precisam ser redefinidos pela professora após aplicar a migration nova.
- Áreas protegidas por papéis nas rotas `/professora/login`, `/professora`, `/aluno/entrar`, `/aluno/inicio`, `/aluno/leitura` e `/aluno/corrida`.
- Cloudflare Pages publica os arquivos estáticos gerados em `dist`.

## Configuração inicial do Supabase

1. Crie um projeto Supabase e configure `.env.local` copiando `.env.example`. Preencha `VITE_SUPABASE_URL` e `VITE_SUPABASE_PUBLISHABLE_KEY` usando os dados do painel **Connect / API Keys**. Somente a chave publicável vai ao navegador; nunca use a chave secret/service role em uma variável `VITE_*`.
2. Instale a Supabase CLI se ainda não estiver instalada, autentique e vincule o projeto:

   ```sh
   npx supabase login
   npx supabase link --project-ref SEU_PROJECT_REF
   npx supabase db push
   ```

   `db push` aplica, em ordem, as migrations de `supabase/migrations/`. Para executar pelo SQL Editor, aplique os cinco arquivos em ordem pelo nome. A migration `202611300001_learning_platform.sql` é incremental e mantém as quatro migrations anteriores intactas.
3. No painel Supabase Auth, habilite **Anonymous Sign-Ins** para o acesso de alunos. Desative o cadastro público de usuários por senha depois da configuração; a conta docente inicial é criada pela Edge Function protegida abaixo.
4. Gere um segredo forte e aleatório para o primeiro cadastro (por exemplo, `node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"`). Guarde-o em um gerenciador de senhas. Cadastre-o somente como segredo do Supabase:

   ```sh
   npx supabase secrets set TEACHER_SETUP_CODE=COLE_O_SEGREDO_GERADO
   npx supabase functions deploy setup-teacher
   npx supabase functions deploy record-checkin
   npx supabase functions deploy upload-reading
   ```

   `setup-teacher` aceita a criação apenas enquanto a tabela de professores estiver vazia. O código não fica no repositório nem no bundle do app. Após criar Ana Paula, a própria base impede um segundo cadastro inicial.
5. Crie o arquivo `.env.local`, reinicie o servidor Vite e abra a página. Escolha **Sou professora → Configurar a primeira conta**, informe o código secreto, nome, e-mail e uma senha com pelo menos 12 caracteres. A função no backend cria o usuário e o perfil. Depois disso, use o login normal e o fluxo **Esqueci minha senha** para recuperação.
6. Cadastre uma turma e os alunos pelo painel. O PIN inicial aparece uma única vez após o cadastro; para redefini-lo, edite o aluno e gere um novo PIN. Entregue os dados individualmente em canal privado.

O frontend usa `SUPABASE_PUBLISHABLE_KEYS` e a Edge Function usa `SUPABASE_SECRET_KEYS`, variáveis disponibilizadas pelo Supabase no runtime atual. Não copie a chave secret para `.env.local`.

## Rodar, testar e compilar

Requer Node.js 22.6+ e npm.

```sh
npm install
npm run dev
npm test
npm run build
```

Abra o endereço local exibido pelo Vite. `npm test` executa verificações de pontos, PIN, URLs do YouTube, rotas, PWA e proteções estáticas das migrations. Sem aplicar a migration nova em um projeto de teste, não é possível concluir testes reais de banco nem validar RLS em execução.

## O que já está conectado ao banco

- Criar, editar, arquivar e excluir turmas vazias.
- Cadastrar, editar, transferir e arquivar alunos; código de acesso aleatório, PIN com hash BCrypt e QR aleatório.
- Login docente, configuração inicial de docente pelo backend, logout e recuperação de senha.
- Login de aluno por código/PIN ou QR/PIN usando Supabase Anonymous Auth.
- Criar e editar regras, pontuar uma ou várias pessoas na mesma turma e salvar o livro-razão de forma transacional.
- Resumo do aluno mostra só quantidades, datas e saldo. Motivos privados só são consultáveis por uma professora da turma.
- Criar recompensas, solicitar, aprovar e confirmar entregas; o saldo é debitado na confirmação e o estoque é bloqueado transacionalmente.
- Ranking limitado às três primeiras posições quando a professora o habilita; nome completo/primeiro nome segue a opção da turma.
- QR com câmera autorizada pela professora, lançamento manual de visto e registro de pontos via Edge Function.
- CSV dos lançamentos disponíveis para a professora.
- Corridas configuráveis por turma, com datas, pontos por leitura, etapas, leituras por etapa, regras e opção de visualização coletiva agregada. Alunos escolhem entre veículos e mascotes originais.
- Minhas Leituras: rascunho, envio e revisão versionada; registro opcional de imagem privada JPG/PNG/WebP até 5 MB; professora aprova com pontos ou pede ajustes. A aprovação trava o registro, soma pontos na carteira existente e avança etapas/conquistas em uma transação.
- Aulas e conteúdos: vídeos YouTube selecionados pela professora, incorporados por `youtube-nocookie.com`, com biblioteca restrita à turma e conclusão registrada uma vez.
- Quizzes e desafios matemáticos: múltipla escolha, verdadeiro/falso, resposta numérica e raciocínio; tentativas, prazo opcional, feedback e relatórios por turma/matéria. O gabarito não é consultável diretamente por alunos.
- Corrida Maluca integra etapas de leituras e atividades concluídas; cada aluno pode escolher veículo, cor e acessório. A visão coletiva mostra somente o próprio estudante e até três colegas com progresso positivo.
- Fotos e resumos ficam acessíveis somente ao próprio aluno e à professora da turma. A professora pode excluir evidências e registros conforme a política escolar; os lançamentos de pontos aprovados permanecem auditáveis.

## Privacidade, segurança e cuidado com estudantes

- Aplique as migrations em um projeto de teste antes de cadastrar estudantes. Não use dados reais durante desenvolvimento.
- A migration educacional nova ainda precisa ser aplicada ao banco para ativar essas telas. Não publique o frontend antes de confirmar a aplicação e os fluxos em projeto de teste.
- RLS separa professores e turmas; alunos acessam somente o próprio perfil. Funções próprias devolvem ao aluno a quantidade/data sem o motivo; a tabela de transações detalhadas é somente para professor.
- PINs não são recuperáveis em texto puro. Uma redefinição produz um novo PIN e substitui o hash. Tentativas erradas são limitadas por credencial.
- Saldo negativo é bloqueado nas operações e resgates. Correções devem ser novos lançamentos auditáveis; não se apagam lançamentos do livro-razão.
- O service worker não intercepta APIs nem requests de dados. A senha/PIN, dados de turma, saldos e históricos não são salvos em caches públicos ou local storage.
- A escola deve definir finalidade, base legal, retenção, transparência e autorizações aplicáveis à LGPD antes de usar dados de crianças.

## PWA e publicação

### Cloudflare Pages

1. Conecte o repositório privado do GitHub a um projeto Cloudflare Pages e selecione a branch de produção (por exemplo, `main`).
2. Use build command `npm run build` e diretório de saída `dist`.
3. Em **Settings → Variables and Secrets**, defina `VITE_SUPABASE_URL` e `VITE_SUPABASE_PUBLISHABLE_KEY` para os ambientes de produção e preview. Essas variáveis são incorporadas ao JavaScript do navegador; use somente a chave publicável. Nunca adicione `SUPABASE_SECRET_KEYS`, `service_role` ou `TEACHER_SETUP_CODE` às variáveis do cliente.
4. Cadastre `TEACHER_SETUP_CODE` como secret da Edge Function Supabase e publique as funções pelo Supabase CLI.
5. Teste no endereço HTTPS de preview. A câmera QR exige contexto seguro (HTTPS ou localhost).

O Cloudflare Pages serve `index.html` para rotas da aplicação quando não existe um `404.html` na raiz do diretório publicado. Não adicione `public/404.html` nem gere `dist/404.html`, pois isso desativa o fallback SPA usado pelas rotas React.

### Instalar no celular

- **Android:** abra o endereço HTTPS no Chrome e escolha **Instalar app** ou **Adicionar à tela inicial** no menu do navegador.
- **iPhone/iPad:** abra o endereço HTTPS no Safari, toque em **Compartilhar** e escolha **Adicionar à Tela de Início**.

- **Computador:** no Chrome, use **Instalar** quando o aviso do Turma em Jogo aparecer ou a opção de instalação no menu do navegador.

O PWA abre em modo standalone compatível com o navegador. O app precisa de conexão para login, pontos, ranking e resgates; o modo offline mantém apenas o shell e nunca enfileira alterações financeiras/escolares.

## Limites conhecidos desta etapa

- A integração de ponta a ponta ainda exige um projeto Supabase: não foram fornecidas credenciais, não apliquei migrations em uma base remota e não criei conta externa.
- Os testes de RLS em execução, aplicação de migration, login com PIN de seis dígitos, Storage privado, quizzes, pontos exatamente uma vez, persistência após recarga e isolamento entre estudantes precisam ser feitos em um projeto Supabase de teste.
- Relatórios/CSV apresentam os lançamentos carregados na turma (últimos 80 no painel); não há filtro por trimestre/mês nesta versão.
- Ainda não há fluxo para apagar aluno com histórico nem editor de missões/conquistas gerais; arquivar mantém o histórico.
- A remoção de leituras apaga suas imagens privadas e seus resumos; lançamentos de pontos já aprovados permanecem no livro-razão.
