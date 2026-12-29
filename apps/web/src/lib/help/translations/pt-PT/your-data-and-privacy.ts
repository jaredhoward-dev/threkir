import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-data-and-privacy',
	title: 'Os seus dados e a sua privacidade',
	summary: 'Veja o que as outras pessoas podem ver, escolha quem vê as novas corridas, transfira tudo o que guardamos sobre si e elimine a sua conta.',
	sections: [
		{
			heading: 'O que as outras pessoas podem ver',
			blocks: [
				{
					type: 'list',
					items: [
						'A sua página de perfil, com o seu nome de apresentação, fotografia, número de seguidores e as suas corridas públicas, pode ser aberta por qualquer pessoa que tenha o link. Com um perfil privado, só os seguidores que aprovar veem as suas corridas e listas de seguidores; consulte [[guide:private-profile-and-follow-requests|Tornar o seu perfil privado e aprovar seguidores]].',
						'As corridas que tornar públicas aparecem no seu perfil e no feed. As corridas privadas só são visíveis para si.',
						'A sua participação num clube público, e tudo o que publicar nele, pode ser vista por quem pode ver o clube.',
						'Enquanto partilha um link em direto, a corrida em curso pode ser vista por qualquer pessoa com o link.',
						'Uma fotografia que marque com **Mostrar na página da prova**, numa corrida pública associada a uma prova, aparece na página pública dessa prova com a legenda e o seu nome. Desmarque-a, ou torne a corrida privada, para a retirar.',
					],
				},
				{
					type: 'p',
					text: 'As zonas de privacidade cortam o início e o fim dos seus trajetos sempre que outra pessoa os vê. Consulte [[guide:privacy-zones|Esconder a sua casa com zonas de privacidade]].',
				},
			],
		},
		{
			heading: 'Escolher quem vê as novas corridas',
			blocks: [
				{
					type: 'steps',
					items: [
						'Na web, abra [[route:/settings/privacy|Privacidade e partilha]] nas Definições e escolha uma **Visibilidade predefinida para novas corridas**. Na app do telemóvel, é **Privacidade predefinida das corridas** em **Privacidade e partilha**, no separador **Tu**.',
						'Para alterar uma única corrida mais tarde, abra-a e toque em **Privado** ou **Público** por baixo do título. Antes de tornar uma corrida pública, pedimos confirmação e mostramos o que as suas zonas de privacidade vão esconder.',
					],
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'Só **Público** torna as novas corridas visíveis para os outros. As corridas ainda não têm uma opção só para seguidores, por isso escolher seguidores como predefinição mantém as novas corridas privadas, e os seus seguidores não as verão.',
				},
				{
					type: 'list',
					items: [
						'**Mostrar-me na pesquisa por nome**: desative para manter a sua conta fora das pesquisas por nome. O seu perfil e as suas corridas públicas continuam a poder ser abertos por qualquer pessoa que tenha o link.',
						'**Mostrar-me em Corredores por perto**, onde estiver disponível: desativado por predefinição. Quando está ativado, os corredores perto da área que definir podem encontrá-lo. Só é guardada uma área aproximada, nunca a sua localização em direto.',
					],
				},
			],
		},
		{
			heading: 'Transferir os seus dados',
			blocks: [
				{
					type: 'p',
					text: 'Na web, abra **Conta** nas Definições e escolha **Transferir os meus dados** em **Os seus dados**. A app do telemóvel tem o mesmo ecrã em **Conta**, no separador **Tu**.',
				},
				{
					type: 'list',
					items: [
						'**Tudo**: um zip com uma lista das suas corridas para uma folha de cálculo, um ficheiro GPX por cada corrida com mapa que outras apps de corrida podem importar, e uma cópia completa da sua conta, com as conversas do coach e as mensagens, que pode restaurar. É criado no nosso servidor, por isso pode fechar a app; avisamos quando estiver pronto, e fica guardado 7 dias.',
						'**Uma lista das minhas corridas**: um ficheiro de folha de cálculo com uma linha por corrida, nas suas unidades e na sua hora local.',
						'**Outros formatos** tem as opções anteriores: uma cópia de segurança feita no seu dispositivo, as suas corridas em JSON na web e os ficheiros GPX sozinhos. As contas gratuitas podem pedir uma transferência ao nosso servidor duas vezes por hora; as contas Pro, oito vezes.',
						'Para recuperar uma cópia, abra **Importar corridas** em **Os seus dados** e escolha **Restaurar uma cópia**.',
					],
				},
			],
		},
		{
			heading: 'Restaurar algo que eliminou',
			blocks: [
				{
					type: 'p',
					text: 'Só quando o Threkir o ativar: um registo alimentar, um treino de ginásio, uma rotina de ginásio, um plano de sessão, uma refeição guardada ou uma receita que elimine vai para **Eliminados recentemente** e fica lá 28 dias. Depois disso, é eliminado definitivamente. Enquanto não estiver ativado, tudo o que eliminar é apagado definitivamente de imediato.',
				},
				{
					type: 'steps',
					items: [
						'Na web, abra **Conta** nas Definições e depois **Eliminados recentemente** em **Os seus dados**. Na app do telemóvel, está em **Conta**, no separador **Tu**.',
						'Selecione **Restaurar** para recuperar um item. A página mostra quanto tempo resta a cada um.',
						'Para apagar um item mais cedo, selecione **Eliminar definitivamente** e confirme. Na web, também pode escolher **Eliminar definitivamente** ao eliminar um treino de ginásio, uma rotina de ginásio ou um plano de sessão.',
					],
				},
				{
					type: 'p',
					text: 'Se uma aula de um clube usar uma rotina de ginásio ou um plano de sessão que elimine, a aula perde-o de imediato. Ao restaurar, só volta à aula se ainda a organizar e se nada mais tiver sido associado entretanto.',
				},
				{
					type: 'note',
					tone: 'caution',
					text: 'As corridas são ativadas em separado. Depois disso, uma corrida restaurada volta com o mapa, as fotos, os kudos e os comentários. Se o Threkir disser que não é possível anular a eliminação, a corrida é apagada definitivamente de imediato.',
				},
			],
		},
		{
			heading: 'Eliminar a sua conta',
			blocks: [
				{
					type: 'steps',
					items: [
						'Transfira primeiro tudo o que quiser guardar. A eliminação não pode ser desfeita.',
						'Na web, abra **Conta** nas Definições e selecione **Eliminar conta** em **Zona de perigo**. Na app do telemóvel, abra **Conta** no separador **Tu** e toque em **Eliminar conta**.',
						'Escreva ELIMINAR para confirmar e depois selecione **Eliminar a minha conta** na web ou **Eliminar** na app.',
					],
				},
				{
					type: 'p',
					text: 'Isto remove permanentemente a sua conta, corridas, rotas, trajetos, participações em clubes e preferências dos nossos servidores. Se eliminar a conta na app do telemóvel, as suas corridas e rotas também são removidas desse telemóvel, incluindo as que ainda não foram carregadas. As corridas que nunca fizeram parte desta conta ficam lá.',
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Não consegue entrar na app? [[route:/delete-account|Eliminar a sua conta]] explica como pedir a eliminação sem ela.',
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
