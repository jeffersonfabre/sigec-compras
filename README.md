# SIGEC · Autorização de Compras Jesban

Sistema web para autorizar compras da Jesban num fluxo de 8 etapas, com assinatura datada de cada responsável, tempo gasto por etapa e nota fiscal obrigatória para encerrar.

## Fluxo

1. **Solicitação** (unidade): pedido escrito e/ou documento anexo; o número `JES-AAAA-NNNN` é gerado automaticamente.
2. **Distribuição** (coordenador de compras): define o comprador.
3. **Cotação** (comprador): até 3 propostas; justificativa quando há menos de 3 ou a escolhida não é a mais barata.
4. **Aprovação administrativa**: aprovar, devolver para nova cotação ou reprovar. Quem cotou não pode aprovar.
5. **Verificação financeira**: disponibilidade, condição e vencimento.
6. **Fechamento da compra**: fornecedor, valor final, nº da ordem de compra.
7. **Recebimento** (unidade): completo ou com divergência.
8. **Nota fiscal e encerramento**: número e arquivo da NF obrigatórios.

Cada assinatura grava nome, função, conta e data/hora. O banco também guarda uma trilha de auditoria própria (tabela `auditoria`), com data e hora do servidor, a cada alteração.

## Estrutura

- `index.html`: o app (HTML/CSS/JS, sem build).
- `config.js`: URL e chave pública do Supabase.
- `supabase/schema.sql`: tabelas, regras de acesso (RLS), contador de pedidos, auditoria e bucket de anexos.
- `vercel.json`: configuração da Vercel (site estático).

## Como implantar

1. O banco já está criado no Supabase (tabelas `sigec_*`). Para um projeto novo, execute `supabase/schema.sql` no SQL Editor.
2. Preencha `config.js` com a Project URL e a chave `anon`/publishable.
3. Importe este repositório na Vercel (framework: Other, sem build).
4. Em Supabase > Authentication > URL Configuration, coloque a URL da Vercel como Site URL.

## Próximos passos sugeridos

- Perfis por pessoa (unidade, comprador, coordenador, financeiro, diretoria) limitando quem assina cada etapa.
- Cadastro de unidades, contratos, fornecedores e materiais.
- Painel da diretoria e relatórios (Excel/PDF).

## Acesso

A primeira pessoa que criar conta e entrar vira **administradora** do SIGEC. As próximas contas ficam "aguardando liberação" até um administrador clicar em **Liberar** na lista "Usuários do SIGEC", no fim da tela principal.
