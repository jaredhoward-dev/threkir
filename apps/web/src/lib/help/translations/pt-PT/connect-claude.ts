import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Ligar o Claude ao seu treino',
	summary: 'Deixe o Claude ler as suas corridas e o seu plano, veja o que pode e não pode ver ou alterar, e retire-lhe o acesso quando quiser.',
	sections: [
		{
			heading: 'Ligar o Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'No Claude, na web ou na app de computador, abra as Definições, depois Conectores, e adicione um conector personalizado com este endereço: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Escolha Ligar. O Claude envia-o para o Threkir; inicie sessão se lhe for pedido.',
						'O Threkir mostra que app está a pedir, o endereço para onde vai voltar e tudo o que ela poderá ver e alterar. Só permita se tiver sido o próprio a começar a ligação a partir desse endereço.',
						'Selecione **Permitir acesso** para ligar, ou **Recusar** para parar. Em qualquer dos casos, volta ao Claude.',
					],
				},
				{
					type: 'p',
					text: 'Depois de ligado, o Claude pode usar o seu treino em qualquer conversa, incluindo na app Claude no telemóvel. Pergunte-lhe, por exemplo, como correu a sua semana ou o que o seu plano tem para amanhã.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'As apps ligadas são para membros com 18 anos ou mais, e tem de ter confirmado primeiro a sua idade no Threkir. Para usar o Threkir no Claude Code, adicione-o no Claude como indicado acima e inicie sessão no Claude Code com a mesma conta Claude. Adicionar este endereço diretamente no Claude Code ainda não funciona.',
				},
			],
		},
		{
			heading: 'O que uma app ligada pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os resumos das suas corridas: data, tipo de atividade, distância, tempo, ritmo, tempo em movimento e ritmo em movimento, desnível, parciais e voltas.',
						'Os seus totais semanais, as suas metas, as suas provas e os seus recordes pessoais.',
						'O seu plano de treino, passado e futuro, com os passos e as notas de cada treino. Uma nota que mencione a frequência cardíaca não é enviada.',
						'As suas sessões guiadas, os seus treinos de ginásio (exercícios, séries, repetições e cargas) e as suas rotinas de ginásio.',
						'Só se tiver dado o consentimento de dados de saúde: o seu registo alimentar, a água que registou em cada dia, as suas metas nutricionais diárias e a pontuação de check-in que deu antes de uma sessão guiada.',
						'Só quando o Threkir o ativar, e só para uma app em que o ligar: os títulos e as notas das suas corridas. É uma escolha à parte para cada app, desligada até a ligar, porque as notas podem conter dados de saúde. Um título ou uma nota que menciona a frequência cardíaca não é enviado.',
						'Só quando o Threkir o ativar: os seus ténis e bicicletas, o nome e a distância das suas rotas guardadas, as suas medalhas, sequências e desafios, e as suas unidades, o primeiro dia da semana e a atividade predefinida.',
						'Só quando o Threkir o ativar, e apenas se tiver dado o consentimento de dados de saúde: as suas pontuações de prontidão e de carga de treino, e as suas refeições guardadas, receitas e plano de nutrição.',
					],
				},
			],
		},
		{
			heading: 'O que uma app ligada pode alterar',
			blocks: [
				{
					type: 'p',
					text: 'Uma app ligada só pode fazer alterações onde o Threkir as ativou. O ecrã de consentimento enumera-as antes de ligar a app.',
				},
				{
					type: 'list',
					items: [
						'Os seus próprios planos de sessão: criá-los, editá-los e eliminá-los.',
						'O seu registo alimentar, se tiver dado o consentimento de dados de saúde: adicionar refeições, e alterar ou eliminar refeições que ela adicionou nos últimos 30 dias.',
						'O seu treino: registar uma corrida de que lhe fale, e mover, editar, adicionar ou ignorar treinos planeados. Uma alteração pode ser desfeita até o treino estar feito ou ser alterado de novo, e uma alteração a um plano do seu treinador vai primeiro para o seu treinador, a não ser que escolha outra coisa. A app pode remover uma corrida que ela própria registou se não a tiver alterado desde então. Também pode preparar um plano novo completo, que só começa quando o iniciar na app.',
						'A sua meta de distância semanal e as suas outras metas de corrida, só depois de dizer que sim: defini-las, alterá-las ou removê-las. Cada alteração pode ser desfeita.',
						'As suas rotinas de ginásio: criar novas e eliminar as que ela criou.',
						'Só quando o Threkir o ativar: registar um treino de ginásio ou uma sessão guiada de que lhe fale, e remover o que ela registou se não o tiver alterado desde então.',
						'Só quando o Threkir o ativar, e apenas se tiver dado o consentimento de dados de saúde: guardar um peso corporal que lhe indicar.',
						'Só quando o Threkir o ativar: marcar um treino planeado como feito ou não feito; pausar, retomar ou mudar o nome de um plano; adicionar ou alterar uma prova e o seu tempo-alvo; e adicionar ténis e bicicletas.',
						'Só quando o Threkir o ativar, e apenas se tiver dado o consentimento de dados de saúde: adicionar a água que lhe disser que bebeu, e alterar ou remover a água que ela adicionou nos últimos 30 dias. Esta permissão não deixa a app alterar a água que adicionou pessoalmente no Threkir.',
						'Só quando o Threkir o ativar, e apenas se tiver dado o consentimento de dados de saúde: registar uma das suas refeições guardadas ou receitas. Isto não permite à app alterar a refeição guardada nem a receita.',
						'Só quando o Threkir o ativar, e apenas se tiver dado o consentimento de dados de saúde: criar um plano de nutrição se não estiver a seguir nenhum. A app não pode alterar nem eliminar um plano de nutrição.',
					],
				},
			],
		},
		{
			heading: 'Editar e eliminar o que registou',
			blocks: [
				{
					type: 'p',
					text: 'Uma app ligada não pode editar nem eliminar as corridas, treinos de ginásio, rotinas, sessões guiadas terminadas e refeições registadas por si, a não ser que o permita. Só o pode fazer quando o Threkir o ativar. A partir daí, funciona assim:',
				},
				{
					type: 'list',
					items: [
						'Só quando o Threkir o ativar, escolhe um nível para cada app: só leitura; adicionar; ou adicionar, editar e eliminar. Se o Threkir ativar depois algo que não constava do ecrã de consentimento de uma app ligada, isso fica desativado para essa app até a ligar outra vez ou o permitir.',
						'Na maioria destas alterações, o Threkir pergunta-lhe primeiro, e é a si que cabe aprová-las, na conversa ou no Threkir. Só quando o Threkir o ativar é que a pergunta pode aparecer na conversa. Vem do Threkir e mostra o que tem agora e como ficaria. Só a sua própria resposta conta. Se não responder, nada muda: a pergunta espera 24 horas em **À sua espera**, em **Conta**, nas Definições. Algumas alterações acontecem logo. Pode desfazer estas: aposentar uns ténis ou uma bicicleta, indicar os ténis ou a bicicleta que usou numa corrida, mudar o nome de uma rota guardada, vincular uma corrida a essa rota. Terminar um plano não pode ser desfeito, por isso o Threkir pergunta-lhe sempre primeiro: o seu plano só termina se disser que sim.',
						'O que a app elimina fica 28 dias em **Eliminados recentemente**, em **Conta**, nas Definições. Pode restaurá-lo, ou eliminá-lo definitivamente em qualquer altura. Veja [[guide:your-data-and-privacy|Os seus dados e a sua privacidade]].',
						'As atividades da Saúde da Apple, da Conexão Saúde, do Strava e da Garmin ficam como estão. O mesmo acontece à distância e ao tempo de uma corrida que gravou.',
						'Com o último nível, também pode alterar os seus ténis, bicicletas, rotas guardadas, água registada, refeições guardadas, receitas, unidades, primeiro dia da semana e atividade predefinida.',
					],
				},
			],
		},
		{
			heading: 'O que uma app ligada não pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os seus percursos GPS ou por onde correu.',
						'A sua frequência cardíaca.',
						'Nada de quatro fontes: Saúde da Apple, Conexão Saúde, Strava e Garmin. Uma app ligada só fica a saber alguns factos sobre elas, como quantas atividades ficaram de fora numa semana, para lhe poder dizer quando faltam algumas.',
						'O seu peso, altura, idade e sexo.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como essas quatro fontes ficam de fora, os totais semanais de uma app ligada podem ser inferiores aos do Threkir. Veja [[guide:your-data-and-privacy|Os seus dados e a sua privacidade]] para saber como o Threkir trata os seus dados.',
				},
			],
		},
		{
			heading: 'Desligar uma app',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web, abra [[route:/settings/integrations|Integrações]] nas Definições.',
						'Em **Apps ligadas**, encontre a app, selecione **Remover acesso** e confirme.',
					],
				},
				{
					type: 'p',
					text: 'A app perde o acesso de imediato. Para a voltar a usar, ligue-a de novo a partir dessa app.',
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
