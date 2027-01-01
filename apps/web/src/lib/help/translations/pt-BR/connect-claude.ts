import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Conecte o Claude ao seu treino',
	summary: 'Deixe o Claude ler suas corridas e seu plano, veja o que ele pode e não pode ver ou alterar, e remova o acesso quando quiser.',
	sections: [
		{
			heading: 'Conectar o Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'No Claude, na web ou no aplicativo para computador, abra Configurações, depois Conectores, e adicione um conector personalizado com este endereço: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Escolha Conectar. O Claude leva você ao Threkir; faça login se for pedido.',
						'O Threkir mostra qual app está pedindo, o endereço para onde você vai voltar e tudo o que ele poderá ver e alterar. Só permita se foi você que começou a conexão a partir desse endereço.',
						'Selecione **Permitir acesso** para conectar, ou **Recusar** para parar. Nos dois casos, você volta ao Claude.',
					],
				},
				{
					type: 'p',
					text: 'Depois de conectado, o Claude pode usar seu treino em qualquer conversa, inclusive no app do Claude no celular. Pergunte, por exemplo, como foi sua semana ou o que seu plano tem para amanhã.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Os apps conectados são para membros com 18 anos ou mais, e você precisa ter confirmado sua idade no Threkir antes. Para usar o Threkir no Claude Code, adicione-o no Claude como mostrado acima e faça login no Claude Code com a mesma conta do Claude. Adicionar este endereço direto no Claude Code ainda não funciona.',
				},
			],
		},
		{
			heading: 'O que um app conectado pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os resumos das suas corridas: data, tipo de atividade, distância, tempo, ritmo, tempo em movimento e ritmo em movimento, ganho de elevação, parciais e voltas.',
						'Seus totais semanais, suas metas, suas provas e seus recordes pessoais.',
						'Seu plano de treino, passado e futuro, com as etapas e as notas de cada treino. Uma nota que menciona a frequência cardíaca não é enviada.',
						'Suas sessões guiadas, seus treinos de academia (exercícios, séries, repetições e cargas) e suas rotinas de academia.',
						'Só se você tiver dado o consentimento de dados de saúde: seu registro alimentar, a água que você registrou em cada dia, suas metas nutricionais diárias e a nota de check-in que você deu antes de uma sessão guiada.',
						'Só quando o Threkir ativar, e só para um app em que você ligar: os títulos e as notas das suas corridas. É uma escolha à parte para cada app, desligada até você ligar, porque as notas podem conter dados de saúde. Um título ou uma nota que menciona a frequência cardíaca não é enviado.',
						'Só quando o Threkir ativar: seus tênis e bicicletas, o nome e a distância das suas rotas salvas, suas medalhas, sequências e desafios, e suas unidades, o primeiro dia da semana e a atividade padrão.',
						'Só quando o Threkir ativar, e apenas se você tiver dado o consentimento de dados de saúde: suas pontuações de prontidão e de carga de treino, e suas refeições salvas, receitas e plano de nutrição.',
					],
				},
			],
		},
		{
			heading: 'O que um app conectado pode alterar',
			blocks: [
				{
					type: 'p',
					text: 'Um app conectado só pode fazer alterações onde o Threkir as ativou. A tela de consentimento lista todas antes de você conectar.',
				},
				{
					type: 'list',
					items: [
						'Seus próprios planos de sessão: criar, editar e excluir.',
						'Seu registro alimentar, se você tiver dado o consentimento de dados de saúde: adicionar refeições, e alterar ou excluir refeições que ele adicionou nos últimos 30 dias.',
						'Seu treino: registrar uma corrida que você contar a ele, e mover, editar, adicionar ou ignorar treinos planejados. Uma alteração pode ser desfeita até o treino ser feito ou alterado de novo, e uma alteração em um plano do seu treinador vai primeiro para o seu treinador, a menos que você escolha outra coisa. O app conectado pode remover uma corrida que ele próprio registrou se você não a tiver alterado desde então. Ele também pode preparar um plano novo inteiro, que só começa quando você o iniciar por conta própria no app.',
						'Sua meta de distância semanal e suas outras metas de corrida, só depois que você disser sim: definir, alterar ou remover. Toda alteração pode ser desfeita.',
						'Suas rotinas de academia: criar novas e excluir as que ele criou.',
						'Só quando o Threkir ativar: registrar um treino de academia ou uma sessão guiada que você contar a ele, e remover o que ele registrou se você não tiver alterado desde então.',
						'Só quando o Threkir ativar, e apenas se você tiver dado o consentimento de dados de saúde: salvar um peso corporal que você informar.',
						'Só quando o Threkir ativar: marcar um treino planejado como feito ou não feito; pausar, retomar ou renomear um plano; adicionar ou alterar uma prova e seu tempo-alvo; e adicionar tênis e bicicletas.',
						'Só quando o Threkir ativar, e apenas se você tiver dado o consentimento de dados de saúde: adicionar a água que você disser que bebeu, e alterar ou remover a água que ele adicionou nos últimos 30 dias. Isso não permite que ele altere a água que você adicionou por conta própria.',
						'Só quando o Threkir ativar, e apenas se você tiver dado o consentimento de dados de saúde: registrar uma das suas refeições salvas ou receitas. Isso não permite que ele altere a refeição salva nem a receita.',
						'Só quando o Threkir ativar, e apenas se você tiver dado o consentimento de dados de saúde: criar um plano de nutrição se você não estiver seguindo nenhum. Ele não pode alterar nem excluir um plano de nutrição.',
					],
				},
			],
		},
		{
			heading: 'Editar e excluir o que você registrou',
			blocks: [
				{
					type: 'p',
					text: 'Um app conectado não pode editar nem excluir as corridas, treinos de academia, rotinas, sessões guiadas concluídas e refeições que você registrou por conta própria, a menos que você permita. Você só pode fazer isso quando o Threkir ativar. A partir daí, funciona assim:',
				},
				{
					type: 'list',
					items: [
						'Só quando o Threkir ativar, você escolhe um nível para cada app: só leitura; adicionar; ou adicionar, editar e excluir. Se depois o Threkir ativar algo que não constava na tela de consentimento de um app conectado, isso fica desativado para esse app até você conectá-lo de novo ou permitir.',
						'Na maioria dessas alterações, o Threkir pergunta a você primeiro, e você aprova no chat ou no Threkir. Só quando o Threkir ativar, a pergunta pode aparecer no chat. Ela vem do Threkir e mostra o que você tem agora e como ficaria. Só a sua própria resposta conta. Se você não responder, nada muda: a pergunta espera 24 horas em **Aguardando você**, em **Conta**, nas Configurações. Algumas alterações acontecem na hora. Você pode desfazer estas: aposentar um tênis ou uma bicicleta, indicar o tênis ou a bicicleta que você usou em uma corrida, renomear uma rota salva, vincular uma corrida a essa rota. Encerrar um plano não pode ser desfeito, então o Threkir sempre pergunta a você primeiro: seu plano só é encerrado se você disser sim.',
						'O que o app exclui fica 28 dias em **Excluídos recentemente**, em **Conta**, nas Configurações. Você pode restaurar, ou excluir de vez a qualquer momento. Veja [[guide:your-data-and-privacy|Seus dados e sua privacidade]].',
						'As atividades da Saúde da Apple, da Conexão Saúde, do Strava e da Garmin ficam como estão. O mesmo vale para a distância e o tempo de uma corrida que você gravou.',
						'Com o último nível, ele também pode alterar seus tênis, bicicletas, rotas salvas, água registrada, refeições salvas, receitas, unidades, primeiro dia da semana e atividade padrão.',
					],
				},
			],
		},
		{
			heading: 'O que um app conectado não pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Seus trajetos de GPS ou por onde você correu.',
						'Sua frequência cardíaca.',
						'Nada de quatro fontes: Saúde da Apple, Conexão Saúde, Strava e Garmin. Um app conectado só fica sabendo de alguns fatos sobre elas, como quantas atividades ficaram de fora em uma semana, para poder avisar quando faltam algumas.',
						'Seu peso, altura, idade e sexo.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como essas quatro fontes ficam de fora, os totais semanais de um app conectado podem ser menores que os do Threkir. Veja [[guide:your-data-and-privacy|Seus dados e sua privacidade]] para saber como o Threkir trata seus dados.',
				},
			],
		},
		{
			heading: 'Desconectar um app',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web, abra [[route:/settings/integrations|Integrações]] em Configurações.',
						'Em **Apps conectados**, encontre o app, selecione **Remover acesso** e confirme.',
					],
				},
				{
					type: 'p',
					text: 'O app perde o acesso na hora. Para usar de novo, conecte-o outra vez pelo próprio app.',
				},
			],
		},
	],
	sources: {
		'title': '243429f98990f181',
		'summary': 'a62dd741e093c021',
		's0.heading': 'afbabbba4f2d2481',
		's0.b0.i0': '7e474de1af2372a0',
		's0.b0.i1': '9482f2ecd0dba5e3',
		's0.b0.i2': '83259a825df789f9',
		's0.b0.i3': '567f0bfda9b46a03',
		's0.b1': '955f6395e9720d9f',
		's0.b2': 'd6d42c3a6d02baee',
		's1.heading': '2e1291aa439efb1c',
		's1.b0.i0': '7be3a2824944a98b',
		's1.b0.i1': 'a3f85f8691a60cab',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': 'a39e0cf3717de8bb',
		's1.b0.i4': '9efded42bad3aa5a',
		's1.b0.i5': '420724303ab577c0',
		's1.b0.i6': 'eb28db4dfa83e03f',
		's1.b0.i7': 'da9db59c998938bf',
		's2.heading': 'c6c431deae8bd02c',
		's2.b0': '93ec7ebd022f6e0e',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '0f351b994abbfcb6',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': '1655523eb54383bb',
		's2.b1.i5': '7780e86679692e75',
		's2.b1.i6': 'bb6dfccffc38d8c0',
		's2.b1.i7': '223c71b7128210b7',
		's2.b1.i8': '6def49498f387157',
		's2.b1.i9': 'f46549de63c02e2e',
		's2.b1.i10': '8fa49ce2ebc5848f',
		's3.heading': 'cc8afd6e855b7d29',
		's3.b0': '7de1ebcaa92433c0',
		's3.b1.i0': '39ffe2ebde18564a',
		's3.b1.i1': 'ede4f7346e11902f',
		's3.b1.i2': '407a4961140c83a6',
		's3.b1.i3': '32523a7b9225867c',
		's3.b1.i4': 'd2fdd25b4fad99ac',
		's4.heading': '67feff885012246b',
		's4.b0.i0': 'e097a8ee8903e42b',
		's4.b0.i1': 'b2e0a2eaaeb3ecb2',
		's4.b0.i2': '05edcff2de08ddfa',
		's4.b0.i3': '2b6cd5c37e365cc3',
		's4.b1': 'ef16fc85624d833a',
		's5.heading': '74deb654c313954d',
		's5.b0.i0': '444fa84698007fb7',
		's5.b0.i1': 'fc8d53f95c0e7fa5',
		's5.b1': '9a70ab5e7b789189',
	},
};
