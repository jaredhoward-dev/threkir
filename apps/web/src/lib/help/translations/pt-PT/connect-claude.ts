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
						'No Claude, na web ou na aplicação de computador, abra as Definições, depois Conectores, e adicione um conector personalizado com este endereço: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'Escolha Ligar. O Claude envia-o para o Threkir; inicie sessão se lhe for pedido.',
						'O Threkir mostra que aplicação está a pedir, o endereço para onde vai voltar e tudo o que ela poderá ver e alterar. Só permita se tiver sido o próprio a começar a ligação a partir desse endereço.',
						'Selecione **Permitir acesso** para ligar, ou **Recusar** para parar. Em qualquer dos casos, volta ao Claude.',
					],
				},
				{
					type: 'p',
					text: 'Depois de ligado, o Claude pode usar o seu treino em qualquer conversa, incluindo na aplicação Claude no telemóvel. Pergunte-lhe, por exemplo, como correu a sua semana ou o que o seu plano tem para amanhã.',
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
						'Só se tiver dado consentimento para dados de saúde: o seu registo alimentar, a água que registou em cada dia, as suas metas nutricionais diárias e a pontuação de check-in que deu antes de uma sessão guiada.',
					],
				},
			],
		},
		{
			heading: 'O que uma app ligada pode alterar',
			blocks: [
				{
					type: 'p',
					text: 'Uma app ligada só pode fazer alterações onde o Threkir as ativou. O ecrã de consentimento enumera-as, por isso aceita tudo de uma só vez.',
				},
				{
					type: 'list',
					items: [
						'Os seus próprios planos de sessão: criá-los, editá-los e eliminá-los.',
						'O seu registo alimentar, se tiver dado o consentimento de dados de saúde: adicionar refeições, e alterar ou eliminar refeições que ela adicionou nos últimos 30 dias.',
						'O seu treino: registar uma corrida de que lhe fale, e mover, editar, adicionar ou ignorar treinos planeados. Uma alteração pode ser desfeita até o treino estar feito ou ser alterado de novo, e uma alteração a um plano do seu treinador vai primeiro para o seu treinador, a não ser que escolha outra coisa. Também pode preparar um plano novo completo, que só começa quando o iniciar na app.',
						'A sua meta de distância semanal e as suas outras metas de corrida, só depois de dizer que sim: defini-las, alterá-las ou removê-las. Cada alteração pode ser desfeita.',
						'As suas rotinas de ginásio: criar novas e eliminar as que ela criou. As rotinas que fez ficam como estão.',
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
					text: 'Como essas quatro fontes ficam de fora, os totais semanais de uma app ligada podem ser inferiores aos da app. Veja [[guide:your-data-and-privacy|Os seus dados e a sua privacidade]] para saber como o Threkir trata os seus dados.',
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
		's2.heading': 'c6c431deae8bd02c',
		's2.b0': '1a32910f82221e70',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': 'f6086a82db2c864f',
		's2.b1.i3': '44fab601485f352c',
		's2.b1.i4': 'a5b3df8957d8fb59',
		's3.heading': '67feff885012246b',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': '05edcff2de08ddfa',
		's3.b0.i3': '2b6cd5c37e365cc3',
		's3.b1': '32f6b94b0a79c6fe',
		's4.heading': '74deb654c313954d',
		's4.b0.i0': '444fa84698007fb7',
		's4.b0.i1': 'fc8d53f95c0e7fa5',
		's4.b1': '9a70ab5e7b789189',
	},
};
