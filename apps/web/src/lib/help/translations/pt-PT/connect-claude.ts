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
					text: 'As apps ligadas são para membros com 18 anos ou mais, e tem de ter confirmado primeiro a sua idade no Threkir.',
				},
			],
		},
		{
			heading: 'O que o Claude pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os resumos das suas corridas: data, tipo de atividade, distância, tempo, ritmo, tempo e ritmo em movimento, desnível, parciais por quilómetro e por milha, voltas, se introduziu a corrida à mão e se a terminou.',
						'Os seus totais semanais, as suas provas e os seus recordes pessoais.',
						'Os seus objetivos: o objetivo de distância semanal, os outros objetivos de corrida, e a prova-alvo e o tempo-alvo do seu plano de treino atual.',
						'O seu plano de treino: treinos passados e futuros com os seus passos e notas, como cada um foi concluído, e se o plano foi escrito por si, por um treinador ou por um modelo. Uma nota que mencione a frequência cardíaca é retida.',
						'As suas sessões guiadas, e os seus treinos de ginásio (exercícios, séries, repetições e cargas) e as suas rotinas de ginásio.',
						'Só se deu consentimento para dados de saúde: a pontuação de check-in (0 a 10) que deu antes de uma sessão guiada, com a pergunta.',
						'Só se deu consentimento para dados de saúde: o seu diário alimentar (alimentos, calorias e nutrientes de cada refeição, e os totais de cada dia), a água que registou em cada dia, e os seus objetivos diários de nutrição com o que falta deles.',
					],
				},
			],
		},
		{
			heading: 'O que o Claude pode alterar',
			blocks: [
				{
					type: 'p',
					text: 'Cada alteração abaixo só funciona depois de o Threkir a ativar. O ecrã de consentimento lista todas, por isso concorda com tudo de uma vez.',
				},
				{
					type: 'list',
					items: [
						'Os seus próprios planos de sessão: criá-los, editá-los e eliminá-los. Os planos de clube e tudo o resto ficam como estão.',
						'Rotinas de ginásio: criá-las com exercícios, séries, repetições e cargas, e eliminar as que criou. As rotinas que fez ficam como estão.',
						'O seu diário alimentar, só se deu consentimento para dados de saúde: adicionar registos (alimento, refeição, hora, calorias e nutrientes), e alterar ou eliminar registos que adicionou nos últimos 30 dias. Não pode alterar registos que fez por si.',
						'O seu treino: registar uma corrida que lhe diga que fez (sem GPS nem frequência cardíaca), e mover, editar, adicionar ou saltar treinos planeados. Também pode preparar um plano novo inteiro, que só começa quando o iniciar na aplicação. Uma alteração pode ser anulada até o treino estar feito ou ser alterado de novo, e um plano do seu treinador vai primeiro para o seu treinador, a menos que escolha outra coisa.',
						'Uma corrida que registe recebe a sua visibilidade predefinida para corridas novas: se for pública, qualquer pessoa a pode ver e os seus seguidores são avisados.',
						'Os seus objetivos, só depois de dizer que sim: o objetivo de distância semanal e os outros objetivos de corrida, que pode definir, alterar ou remover. Cada alteração pode ser anulada. A prova-alvo e o tempo-alvo do seu plano só mudam através do plano.',
					],
				},
			],
		},
		{
			heading: 'O que o Claude não pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os seus percursos de GPS ou onde correu.',
						'A sua frequência cardíaca.',
						'Corridas importadas do Strava ou do Garmin, ou qualquer coisa do Apple Saúde ou do Health Connect. O Claude só fica a saber quantas ficaram de fora de uma semana, de um dia ou de uma verificação do plano, se alguma é mais rápida do que um recorde que mostra, que treinos planeados alguma concluiu, e se alguma se sobrepõe a uma corrida que tenta registar.',
						'O seu peso, a sua altura, a sua idade e o seu sexo, embora o seu objetivo de proteína acompanhe o seu peso.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como essas quatro fontes ficam de fora, os totais semanais do Claude podem ser inferiores aos da aplicação. Veja [[guide:your-data-and-privacy|Os seus dados e a sua privacidade]] para saber como o Threkir trata os seus dados.',
				},
			],
		},
		{
			heading: 'Desligar o Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web ou na aplicação, abra [[route:/settings/integrations|Integrações]] nas Definições.',
						'Em **Apps ligadas**, encontre o Claude, selecione **Remover acesso** e confirme.',
					],
				},
				{
					type: 'p',
					text: 'O Claude perde o acesso de imediato. Para o voltar a usar, ligue-o de novo a partir do Claude.',
				},
				{
					type: 'p',
					text: 'Se ligou o Claude a partir de vários sítios, o cartão na web lista cada ligação com a data e o endereço para onde o leva de volta. Selecione **Remover** para remover uma, ou **Remover acesso** para as remover todas.',
				},
				{
					type: 'p',
					text: 'O Threkir envia-lhe um e-mail sempre que uma app é ligada à sua conta, para que possa remover uma que não reconheça.',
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
		's0.b2': '2be4827d773de564',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': '0af85c0ef3c89f82',
		's1.b0.i1': '499906be736aa46f',
		's1.b0.i2': '94893a11914c47e3',
		's1.b0.i3': '0f19961256fcfd48',
		's1.b0.i4': 'c8871974cf10cc34',
		's1.b0.i5': '5d847328cca2f49a',
		's1.b0.i6': '97ab9ea4a91593bc',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '5f3782058b743669',
		's2.b1.i0': 'f5c4be1cdc77bfe9',
		's2.b1.i1': '7329464d93b7c1ed',
		's2.b1.i2': '4ec1c7d27a66f5cf',
		's2.b1.i3': '6a20c6d855a31a77',
		's2.b1.i4': '9106320f40cae592',
		's2.b1.i5': 'db237191a0159a48',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': '61f197c5a940d769',
		's3.b0.i3': 'a149482a1ecb1ea6',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '90b29c6cefeaa3c8',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
		's4.b2': '0aed2da779dd93c4',
		's4.b3': 'e5417af0e192a04d',
	},
};
