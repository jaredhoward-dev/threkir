import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-data-and-privacy',
	title: 'Seus dados e sua privacidade',
	summary: 'Veja o que as outras pessoas podem ver, escolha quem vê as novas corridas, baixe tudo o que temos sobre você e exclua a sua conta.',
	sections: [
		{
			heading: 'O que as outras pessoas podem ver',
			blocks: [
				{
					type: 'list',
					items: [
						'A sua página de perfil, com o seu nome de exibição, foto, contagens de seguidores e as suas corridas públicas, pode ser aberta por qualquer pessoa que tenha o link. Com um perfil privado, só os seguidores que você aprova veem suas corridas e listas de seguidores; veja [[guide:private-profile-and-follow-requests|Deixar seu perfil privado e aprovar seguidores]].',
						'As corridas que você torna públicas aparecem no seu perfil e no feed. As corridas privadas ficam visíveis só para você.',
						'A participação em um clube público, e tudo o que você publica nele, pode ser vista por quem pode ver o clube.',
						'Enquanto você compartilha um link ao vivo, a corrida em andamento pode ser vista por qualquer pessoa que tenha o link.',
						'Uma foto que você marca com **Mostrar na página da prova**, em uma corrida pública vinculada a uma prova, aparece na página pública dessa prova com a legenda e o seu nome. Desmarque-a, ou deixe a corrida privada, para tirá-la de lá.',
					],
				},
				{
					type: 'p',
					text: 'As zonas de privacidade cortam o início e o fim dos seus trajetos onde quer que outra pessoa os veja. Veja [[guide:privacy-zones|Esconder sua casa com zonas de privacidade]].',
				},
			],
		},
		{
			heading: 'Escolher quem vê as novas corridas',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web, abra [[route:/settings/privacy|Privacidade e compartilhamento]] em Configurações e escolha uma **Visibilidade padrão para novas corridas**. No app para celular, é **Privacidade padrão das corridas** em **Privacidade e compartilhamento**, na aba **Você**.',
						'Para mudar uma única corrida depois, abra-a e toque em **Privado** ou **Público** abaixo do título. Antes de tornar uma corrida pública, pedimos confirmação e mostramos o que suas zonas de privacidade vão esconder.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Só **Público** torna as novas corridas visíveis para outras pessoas. As corridas ainda não têm uma opção só para seguidores, então escolher seguidores como padrão mantém as novas corridas privadas, e os seus seguidores não vão vê-las.',
				},
				{
					type: 'list',
					items: [
						'**Exibir-me na busca por nome**: desative para manter a sua conta fora das buscas por nome. O seu perfil e as suas corridas públicas ainda podem ser abertos por qualquer pessoa que tenha o link.',
						'**Mostrar-me em Corredores por perto**, onde estiver disponível: desativado por padrão. Quando ativado, corredores perto da área que você definiu podem encontrar você. Só uma área aproximada é armazenada, nunca a sua localização em tempo real.',
					],
				},
			],
		},
		{
			heading: 'Baixar seus dados',
			blocks: [
				{
					type: 'p',
					text: 'Na web, abra **Conta** em Configurações e escolha **Baixar meus dados** em **Seus dados**. O app do celular tem a mesma tela em **Conta**, na aba **Você**.',
				},
				{
					type: 'list',
					items: [
						'**Tudo**: um zip com uma lista das suas corridas para uma planilha, um arquivo GPX para cada corrida com mapa que outros apps de corrida podem importar, e uma cópia completa da sua conta, com as conversas do coach e as mensagens, que você pode restaurar. Ele é criado no nosso servidor, então você pode fechar o app; avisamos quando estiver pronto, e ele fica guardado por 7 dias.',
						'**Uma lista das minhas corridas**: um arquivo de planilha com uma linha por corrida, nas suas unidades e no seu horário local.',
						'**Outros formatos** tem as opções anteriores: um backup feito no seu aparelho, suas corridas em JSON na web e os arquivos GPX sozinhos. Contas gratuitas podem pedir um download ao nosso servidor duas vezes por hora; contas Pro, oito vezes.',
						'Para trazer uma cópia de volta, abra **Importar corridas** em **Seus dados** e escolha **Restaurar uma cópia**.',
					],
				},
			],
		},
		{
			heading: 'Restaurar algo que você excluiu',
			blocks: [
				{
					type: 'p',
					text: 'Só quando o Threkir ativar: um registro alimentar, um treino de academia, uma rotina de academia, um plano de sessão, uma refeição salva ou uma receita que você excluir vai para **Excluídos recentemente** e fica lá por 28 dias. Depois disso, a exclusão é definitiva. Enquanto não estiver ativado, tudo o que você excluir é apagado de vez na hora.',
				},
				{
					type: 'steps',
					items: [
						'Na web, abra **Conta** em Configurações e depois **Excluídos recentemente** em **Seus dados**. No app para celular, fica em **Conta**, na aba **Você**.',
						'Selecione **Restaurar** para recuperar um item. A página mostra quanto tempo resta para cada um.',
						'Para apagar um item antes, selecione **Excluir de vez** e confirme. Na web, você também pode escolher **Excluir de vez** ao excluir um treino de academia, uma rotina de academia ou um plano de sessão.',
					],
				},
				{
					type: 'p',
					text: 'Se uma aula de um clube usar uma rotina de academia ou um plano de sessão que você excluir, a aula o perde na hora. Ao restaurar, ele só volta para a aula se você ainda a organizar e se nada mais tiver sido associado desde então.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'As corridas são ativadas separadamente. Depois disso, uma corrida restaurada volta com o mapa, as fotos, os kudos e os comentários. Se o Threkir disser que a exclusão não pode ser desfeita, a corrida é apagada de vez na hora.',
				},
			],
		},
		{
			heading: 'Excluir sua conta',
			blocks: [
				{
					type: 'steps',
					items: [
						'Baixe antes tudo o que quiser guardar. A exclusão não pode ser desfeita.',
						'Na web, abra **Conta** em Configurações e selecione **Excluir conta** em **Zona de perigo**. No app para celular, abra **Conta** na aba **Você** e toque em **Excluir conta**.',
						'Digite EXCLUIR para confirmar e depois selecione **Excluir minha conta** na web ou **Excluir** no app.',
					],
				},
				{
					type: 'p',
					text: 'Isso remove permanentemente dos nossos servidores a sua conta, corridas, rotas, trajetos, participações em clubes e preferências. Se você excluir a conta no app do celular, suas corridas e rotas também são removidas desse celular, incluindo as que ainda não foram enviadas. As corridas que nunca fizeram parte desta conta continuam lá.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Não consegue acessar o app? [[route:/delete-account|Excluir sua conta]] explica como pedir a exclusão sem ele.',
				},
			],
		},
	],
	sources: {
		title: 'd180bf422ce3bba9',
		summary: '2b4cc5410b0eb4b6',
		's0.heading': '4158a516fb61f91b',
		's0.b0.i0': '6ef16a07f5e1d2dc',
		's0.b0.i1': '9a700fce5a4094fc',
		's0.b0.i2': 'dc76446c63a054d2',
		's0.b0.i3': '483ea8dba216e43c',
		's0.b0.i4': 'cc3a91ab3dc6a2a6',
		's0.b1': '0bbe7c39a03a9a09',
		's1.heading': 'ac353e580fc0908f',
		's1.b0.i0': 'bf8692c8ac6194c3',
		's1.b0.i1': '8b40e69003586cd6',
		's1.b1': 'bdd9bb09bf384ad6',
		's1.b2.i0': 'aab065e45ac34e20',
		's1.b2.i1': 'af52470fc68dc9fb',
		's2.heading': 'fdbb4b35c4c483a4',
		's2.b0': 'b5d496dd26578a75',
		's2.b1.i0': 'c8a6a0892d69ccb6',
		's2.b1.i1': '6e5ab8a2a6e18194',
		's2.b1.i2': 'ae5734791b24714c',
		's2.b1.i3': 'b4f249757f7867a1',
		's3.heading': '5aeffd23fd4ffca9',
		's3.b0': '593d7ef6d6436807',
		's3.b1.i0': '2ad6ac4e40c012a8',
		's3.b1.i1': 'ee2da43722923b58',
		's3.b1.i2': '2090bc38fc3836e6',
		's3.b2': '744d7f36954d98c9',
		's3.b3': '22ea5a245447a044',
		's4.heading': '7ab60595358e5d64',
		's4.b0.i0': '1ff19ec591d3e32c',
		's4.b0.i1': '4875a916b34863e4',
		's4.b0.i2': '830592d994cabb71',
		's4.b1': '681b3186030b78d0',
		's4.b2': '4abf7820527a0449',
	},
};
