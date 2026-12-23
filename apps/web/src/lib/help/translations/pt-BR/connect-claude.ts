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
						'O Threkir mostra qual app está pedindo, o endereço para onde você vai voltar e tudo o que ele poderá ver e alterar. Só permita se você mesmo começou a conexão a partir desse endereço.',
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
					text: 'Os apps conectados são para membros com 18 anos ou mais, e você precisa ter confirmado sua idade no Threkir antes.',
				},
			],
		},
		{
			heading: 'O que o Claude pode ver',
			blocks: [
				{
					type: 'list',
					items: [
						'Os resumos das suas corridas: data, tipo de atividade, distância, tempo, ritmo, tempo e ritmo em movimento, ganho de elevação, parciais por quilômetro e por milha, voltas, se você digitou a corrida e se você terminou.',
						'Seus totais semanais, suas provas e seus recordes pessoais.',
						'Suas metas: sua meta de distância semanal, suas outras metas de corrida, e a prova-alvo e o tempo-alvo do seu plano de treino atual.',
						'Seu plano de treino: treinos passados e futuros com seus passos e notas, como cada um foi concluído, e se o plano foi escrito por você, por um treinador ou por um modelo. Uma nota que menciona frequência cardíaca é retida.',
						'Suas sessões guiadas, e seus treinos de academia (exercícios, séries, repetições e cargas) e suas rotinas de academia.',
						'Só se você deu consentimento para dados de saúde: a nota de check-in (0 a 10) que você deu antes de uma sessão guiada, com a pergunta.',
						'Só se você deu consentimento para dados de saúde: seu diário alimentar (alimentos, calorias e nutrientes de cada refeição, e os totais de cada dia), a água que você registrou a cada dia, e suas metas diárias de nutrição com o que falta delas.',
					],
				},
			],
		},
		{
			heading: 'O que o Claude pode alterar',
			blocks: [
				{
					type: 'p',
					text: 'Cada alteração abaixo só funciona depois que o Threkir a ativar. A tela de consentimento lista todas, então você concorda com tudo de uma vez.',
				},
				{
					type: 'list',
					items: [
						'Seus próprios planos de sessão: criar, editar e excluir. Planos de clube e todo o resto ficam como estão.',
						'Rotinas de academia: criar com exercícios, séries, repetições e cargas, e excluir as que ele criou. As rotinas que você fez ficam como estão.',
						'Seu diário alimentar, só se você deu consentimento para dados de saúde: adicionar registros (alimento, refeição, horário, calorias e nutrientes), e alterar ou excluir registros que ele adicionou nos últimos 30 dias. Ele não pode alterar registros que você mesmo fez.',
						'Seu treino: registrar uma corrida que você contar que fez (sem GPS nem frequência cardíaca), e mover, editar, adicionar ou pular treinos planejados. Ele também pode preparar um plano novo inteiro, que só começa quando você mesmo o inicia no app. Uma alteração pode ser desfeita até o treino ser feito ou alterado de novo, e um plano do seu treinador vai primeiro para o seu treinador, a menos que você escolha outra coisa.',
						'Uma corrida que ele registra recebe sua visibilidade padrão para corridas novas: se for pública, qualquer pessoa pode vê-la e seus seguidores são avisados.',
						'Suas metas, só depois que você disser sim: sua meta de distância semanal e suas outras metas de corrida, que ele pode definir, alterar ou remover. Cada alteração pode ser desfeita. A prova-alvo e o tempo-alvo do seu plano só mudam pelo seu plano.',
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
						'Seus trajetos de GPS ou onde você correu.',
						'Sua frequência cardíaca.',
						'Corridas importadas do Strava ou do Garmin, ou qualquer coisa do Apple Saúde ou do Health Connect. O Claude só fica sabendo quantas ficaram de fora de uma semana, de um dia ou de uma verificação do plano, se alguma é mais rápida que um recorde que ele mostra, quais treinos planejados alguma concluiu, e se alguma se sobrepõe a uma corrida que ele tenta registrar.',
						'Seu peso, sua altura, sua idade e seu sexo, embora sua meta de proteína acompanhe seu peso.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Como essas quatro fontes ficam de fora, os totais semanais do Claude podem ser menores que os do app. Veja [[guide:your-data-and-privacy|Seus dados e sua privacidade]] para saber como o Threkir trata seus dados.',
				},
			],
		},
		{
			heading: 'Desconectar o Claude',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web ou no app, abra [[route:/settings/integrations|Integrações]] em Configurações.',
						'Em **Apps conectados**, encontre o Claude, selecione **Remover acesso** e confirme.',
					],
				},
				{
					type: 'p',
					text: 'O Claude perde o acesso na hora. Para usar de novo, conecte-o outra vez pelo Claude.',
				},
				{
					type: 'p',
					text: 'Se você conectou o Claude de vários lugares, o cartão na web lista cada conexão com a data e o endereço para onde ela leva você de volta. Selecione **Remover** para remover uma, ou **Remover acesso** para remover todas.',
				},
				{
					type: 'p',
					text: 'O Threkir envia um e-mail sempre que um app é conectado à sua conta, para que você possa remover um que não reconheça.',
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
