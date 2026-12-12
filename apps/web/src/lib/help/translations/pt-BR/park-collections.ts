import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'park-collections',
	title: "Coleções de parques: marque parques, ganhe distintivos, veja os perto de você",
	summary: "O que é uma coleção, como um parque é marcado, por que um parque com várias áreas conta uma vez, os quatro níveis de distintivo e como funciona Parques perto de você.",
	sections: [
		{
			heading: "O que é uma coleção de parques",
			blocks: [
				{ type: 'p', text: "Uma coleção de parques é uma lista de parques que você vai marcando ao correr um percurso de parque em cada um: os parques nacionais dos Estados Unidos, os parques da Virgínia. Encontre-as em [[route:/collections|Coleções de parques]] ou na faixa sob **Corra quando quiser**, em [[route:/races|Provas e percursos]]. Cada cartão mostra quantos parques a lista tem e, se você estiver conectado, quantos já marcou, por exemplo **4 de 32**." },
				{
					type: 'list',
					items: [
						"Uma coleção é uma regra, não uma lista fixa. Quando um parque novo com percurso é adicionado e se encaixa na regra, ele entra na lista sozinho.",
						"A página de um parque indica, sob **Parte de**, em quais coleções ele está, com seu progresso em cada uma.",
						"Abra uma coleção para ver a lista: cada parque, **Feito** ou **Ainda não**, e o dia em que você o correu. Desconectado, a lista continua aparecendo, com a linha **Entre para ver quais você já correu**.",
					],
				},
			],
		},
		{
			heading: "Como um parque é marcado",
			blocks: [
				{ type: 'p', text: "Um parque é marcado quando uma corrida sua é cronometrada em qualquer percurso de parque dentro dele, pela mesma regra dos distintivos de parque: uma corrida a pé, gravada ou importada, que passa por todos os pontos de controle de um percurso enquanto ele está aberto. O dia mostrado é o da primeira corrida assim. Não há nada para apertar: as marcas são calculadas a partir das suas corridas toda vez que você abre a lista." },
				{
					type: 'list',
					items: [
						"Um parque carregado como várias áreas é um só parque. As cinco áreas de Yellowstone são uma só marca, e a lista nomeia o parque inteiro, com o número de áreas ao lado.",
						"Um parque sem nenhum percurso aberto mostra **Fechado por enquanto**. Ele fica na lista, mas só conta para o total quando um percurso reabrir, então um fechamento não bloqueia você nem deixa um parque que ninguém pode correr.",
						"Uma corrida em um percurso fechado não recebe tempo nem marca. Uma marca ganha com o percurso aberto só permanece enquanto o percurso estiver aberto.",
					],
				},
				{ type: 'note', tone: 'caution', text: "Uma corrida é comparada com os percursos de parque nos nossos servidores pouco depois de ser salva ou importada. Uma marca nova pode levar alguns minutos para aparecer." },
			],
		},
		{
			heading: "Os distintivos",
			blocks: [
				{ type: 'p', text: "Cada coleção tem sua própria escada de distintivos com quatro níveis, ganhos com um quarto, metade, três quartos e todos os parques que podem ser corridos: bronze aos 25%, prata aos 50%, ouro aos 75% e platina aos 100%. A proporção é contada sobre os parques com um percurso aberto, o mesmo total que a lista mostra, então o distintivo e a lista sempre concordam." },
				{
					type: 'list',
					items: [
						"Um distintivo nunca é retirado. Um parque adicionado à lista depois reduz sua proporção, mas você mantém todos os níveis ganhos.",
						"Uma coleção com menos de três parques que possam ser corridos não concede distintivo, por mais que você tenha corrido.",
						"Os distintivos de coleção aparecem com seus outros distintivos no perfil e no feed, nomeados pela proporção da lista e não pela coleção, que a lista ao lado nomeia.",
					],
				},
			],
		},
		{
			heading: "Parques perto de você",
			blocks: [
				{ type: 'p', text: "No fim de [[route:/collections|Coleções de parques]], **Parques perto de você** lista os parques com percurso mais próximos de um lugar. Na web, selecione **Usar minha localização** e o navegador pede a posição, ou digite uma cidade ou CEP em **Cidade ou CEP** e escolha um dos lugares oferecidos; só são oferecidos lugares com um parque ao alcance. No app, a lista parte da última vista do mapa que você olhou ou de uma localização que o app já tem, sem perguntar. Escolha depois um raio sob **Em um raio de**: 25, 50, 100 ou 200 km. Cada parque leva à sua página e mostra a que distância fica." },
				{ type: 'note', tone: 'tip', text: "A lista é calculada no seu aparelho e o lugar serve só para ordená-la. Sua localização não é enviada a lugar nenhum; uma cidade ou CEP que você digitar é buscado no provedor de mapas, como qualquer busca de lugares no app. Nada fica salvo, por isso não há distintivo para ela e não é uma coleção que você possa marcar." },
			],
		},
	],
	sources: {
		"title": "9d7c7cbeb557dd85",
		"summary": "6a2d866195638646",
		"s0.heading": "8117e33c7184fac2",
		"s0.b0": "fe242f569e438a7d",
		"s0.b1.i0": "bae41ef2c1491695",
		"s0.b1.i1": "eb4e1d38c42d11c6",
		"s0.b1.i2": "b32a128786edfa3c",
		"s1.heading": "edbda43bb70c0160",
		"s1.b0": "4b3df8135899d763",
		"s1.b1.i0": "e6b944bdfa8ca26c",
		"s1.b1.i1": "9925ac8aee2a73dc",
		"s1.b1.i2": "784757b1e62fb5e7",
		"s1.b2": "6315fba145b403f9",
		"s2.heading": "31806a16d01d14d7",
		"s2.b0": "00300fe59f2fd598",
		"s2.b1.i0": "2530583b27428f53",
		"s2.b1.i1": "59ac5c9ffafb2a54",
		"s2.b1.i2": "2f6994c9f75a77a4",
		"s3.heading": "9955cd5f6584476f",
		"s3.b0": "614283446814924a",
		"s3.b1": "3a0454d49986641a",
	},
};
